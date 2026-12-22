import Foundation

public enum Retimer {
    /// Przenosi czasy ze starych słów na nowy tekst. Niezmienione słowa zachowują swoje czasy,
    /// a zmienione fragmenty dzielą między siebie czas fragmentu, który zastąpiły.
    public static func retime(_ caption: Caption, text: String) -> Caption {
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return caption }
        let old = caption.words
        var result = caption

        var pairs = matches(old.map { key($0.text) }, tokens.map(key))
        pairs.append((old.count, tokens.count))
        var words: [CaptionWord] = []
        var oldIndex = 0
        var newIndex = 0
        for (oldMatch, newMatch) in pairs {
            let replaced = Array(old[oldIndex..<oldMatch])
            let inserted = Array(tokens[newIndex..<newMatch])
            if !inserted.isEmpty {
                if replaced.count == inserted.count {
                    words += zip(inserted, replaced).map {
                        CaptionWord($0, start: $1.start, end: $1.end, highlight: $1.highlight)
                    }
                } else {
                    let nextStart = oldMatch < old.count ? old[oldMatch].start : caption.end
                    let from = replaced.first?.start ?? words.last?.end ?? caption.start
                    let to = replaced.last?.end ?? nextStart
                    if to - from >= minimumWord * Double(inserted.count) {
                        words += distribute(inserted, from: from, to: to)
                    } else if let last = words.popLast() {
                        var shared = distribute([last.text] + inserted, from: last.start, to: max(to, last.end))
                        shared[0].highlight = last.highlight
                        words += shared
                    } else if oldMatch < old.count {
                        // Wstawka przed pierwszym słowem, bez wolnego czasu: dzieli czas z tym słowem.
                        var shared = distribute(
                            inserted + [tokens[newMatch]], from: min(from, old[oldMatch].start), to: old[oldMatch].end)
                        shared[shared.count - 1].highlight = old[oldMatch].highlight
                        words += shared
                        oldIndex = oldMatch + 1
                        newIndex = newMatch + 1
                        continue
                    } else {
                        words += distribute(inserted, from: caption.start, to: caption.end)
                    }
                }
            }
            if oldMatch < old.count, newMatch < tokens.count {
                var kept = old[oldMatch]
                kept.text = tokens[newMatch]
                words.append(kept)
            }
            oldIndex = oldMatch + 1
            newIndex = newMatch + 1
        }
        result.words = words
        return result
    }

    /// Zmienia jedno słowo. Kilka słów dzieli między siebie jego czas, a pusty tekst je usuwa.
    public static func replaceWord(_ caption: Caption, index: Int, text: String) -> Caption {
        guard caption.words.indices.contains(index) else { return caption }
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let old = caption.words[index]
        guard !tokens.isEmpty || caption.words.count > 1 else { return caption }
        var result = caption
        let words = distribute(tokens, from: old.start, to: old.end).map {
            CaptionWord($0.text, start: $0.start, end: $0.end, highlight: old.highlight)
        }
        result.words.replaceSubrange(index...index, with: words)
        return result
    }

    static let minimumWord = 0.08

    /// Dłuższe słowa dostają proporcjonalnie więcej czasu.
    static func distribute(_ tokens: [String], from: Double, to: Double) -> [CaptionWord] {
        let weights = tokens.map { Double($0.count + 1) }
        let total = weights.reduce(0, +)
        var cursor = from
        return zip(tokens, weights).map { token, weight in
            let start = cursor
            cursor += max(0, to - from) * weight / total
            return CaptionWord(token, start: start, end: cursor)
        }
    }

    private static func key(_ text: String) -> String {
        let letters = text.lowercased().filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? text : letters
    }

    private static func matches(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        var table = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var result: [(Int, Int)] = []
        var i = 0
        var j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                result.append((i, j))
                i += 1
                j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return result
    }

    /// Przesunięcie zachowuje rytm, przycięcie skraca skrajne słowa, a gdy zabraknie na nie miejsca,
    /// wszystkie słowa są skalowane do nowego zakresu.
    public static func setTimes(_ caption: Caption, start: Double, end: Double) -> Caption {
        var result = caption
        let start = max(0, start)
        let end = max(start + minimumCaption, end)
        result.start = start
        result.end = end

        let shift = start - caption.start
        if abs((end - caption.end) - shift) < 0.0005 {
            result.words = caption.words.map { $0.timed($0.start + shift, $0.end + shift) }
            return result
        }
        let clamped = caption.words.map {
            $0.timed(min(max($0.start, start), end), min(max($0.end, start), end))
        }
        let hasRoom = zip(clamped, caption.words).allSatisfy { new, old in
            new.end - new.start >= min(minimumWord, old.end - old.start)
        }
        if hasRoom {
            result.words = clamped
        } else {
            let from = caption.words.first?.start ?? caption.start
            let to = max(from + 0.001, caption.words.last?.end ?? caption.end)
            let scale = (end - start) / (to - from)
            result.words = caption.words.map {
                $0.timed(start + ($0.start - from) * scale, start + ($0.end - from) * scale)
            }
        }
        return result
    }

    public static let minimumCaption = 0.1

    /// Przesuwa granicę między słowem `index` a poprzednim, nie naruszając pozostałych słów.
    public static func moveWordStart(_ caption: Caption, index: Int, to time: Double) -> Caption {
        guard index > 0, index < caption.words.count else { return caption }
        let previousStart = caption.highlightWindow(for: index - 1).lowerBound
        let nextStart = caption.highlightWindow(for: index).upperBound
        let lower = previousStart + minimumWord
        let upper = nextStart - minimumWord
        guard lower <= upper else { return caption }
        let time = min(max(time, lower), upper)
        var result = caption
        let previousTouches = caption.words[index].start - caption.words[index - 1].end < 0.02
        result.words[index].start = time
        result.words[index].end = max(result.words[index].end, time + minimumWord)
        if previousTouches || result.words[index - 1].end > time { result.words[index - 1].end = time }
        result.words[index - 1].start = min(result.words[index - 1].start, result.words[index - 1].end)
        if index + 1 < result.words.count {
            result.words[index].end = min(result.words[index].end, result.words[index + 1].start)
        }
        return result
    }
}

public extension Array where Element == Caption {
    func index(at time: Double) -> Int? { firstIndex { $0.contains(time) } }

    mutating func setText(at index: Int, _ text: String) {
        self[index] = Retimer.retime(self[index], text: text)
    }

    /// Czasy są ograniczane sąsiednimi napisami, żeby napisy nigdy się nie nakładały.
    mutating func setTimes(at index: Int, start: Double, end: Double, duration: Double) {
        let lower = index > 0 ? self[index - 1].end : 0
        let upper = Swift.max(lower, index + 1 < count ? self[index + 1].start : duration)
        guard upper - lower >= Retimer.minimumCaption else { return }
        let start = Swift.min(Swift.max(start, lower), upper - Retimer.minimumCaption)
        let end = Swift.min(Swift.max(end, start + Retimer.minimumCaption), upper)
        self[index] = Retimer.setTimes(self[index], start: start, end: end)
    }

    /// Przeciąga krawędź napisu. Gdy wejdzie na sąsiada, sąsiad ustępuje miejsca do minimalnej długości.
    mutating func resize(at index: Int, start: Double? = nil, end: Double? = nil, duration: Double) {
        let shortest = 0.2
        if let start {
            let lower = index > 0 ? self[index - 1].start + shortest : 0
            let time = Swift.max(Swift.min(start, self[index].end - shortest), lower)
            guard time <= self[index].end - Retimer.minimumCaption else { return }
            if index > 0, time < self[index - 1].end {
                self[index - 1] = Retimer.setTimes(self[index - 1], start: self[index - 1].start, end: time)
            }
            self[index] = Retimer.setTimes(self[index], start: time, end: self[index].end)
        }
        if let end {
            let upper = index + 1 < count ? self[index + 1].end - shortest : duration
            let time = Swift.min(Swift.max(end, self[index].start + shortest), upper)
            guard time >= self[index].start + Retimer.minimumCaption else { return }
            if index + 1 < count, time > self[index + 1].start {
                self[index + 1] = Retimer.setTimes(self[index + 1], start: time, end: self[index + 1].end)
            }
            self[index] = Retimer.setTimes(self[index], start: self[index].start, end: time)
        }
    }

    /// Przesuwa cały napis, zatrzymując go na sąsiadach.
    mutating func move(at index: Int, start: Double, duration: Double) {
        let length = self[index].end - self[index].start
        let lower = index > 0 ? self[index - 1].end : 0
        let upper = index + 1 < count ? self[index + 1].start : duration
        guard upper - lower >= length else { return }
        let start = Swift.min(Swift.max(start, lower), upper - length)
        self[index] = Retimer.setTimes(self[index], start: start, end: start + length)
    }

    mutating func split(at index: Int, beforeWord word: Int) {
        let caption = self[index]
        guard word > 0, word < caption.words.count else { return }
        let boundary = Swift.min(Swift.max(caption.words[word].start, caption.start), caption.end)
        let first = Caption(
            id: caption.id, start: caption.start,
            end: Swift.min(boundary, caption.words[word - 1].end + Segmenter.tailHold),
            words: Array<CaptionWord>(caption.words[..<word]), style: caption.style)
        let second = Caption(
            start: boundary, end: caption.end, words: Array<CaptionWord>(caption.words[word...]), style: caption.style)
        replaceSubrange(index...index, with: [first, second])
    }

    /// Cięcie wypada na granicy słów najbliższej głowicy odtwarzania, a poza napisem w środku.
    func splitPoint(at index: Int, time: Double) -> Int? {
        let caption = self[index]
        guard caption.words.count > 1 else { return nil }
        if caption.contains(time) {
            return (1..<caption.words.count).min { abs(caption.words[$0].start - time) < abs(caption.words[$1].start - time) }
        }
        return (caption.words.count + 1) / 2
    }

    /// Wstawia napis w wolne miejsce. Zwraca jego indeks albo nil, gdy nie ma tam miejsca.
    mutating func insert(text: String, at time: Double, duration: Double) -> Int? {
        let index = firstIndex { $0.end > time } ?? count
        let lower = index > 0 ? self[index - 1].end : 0
        let upper = index < count ? self[index].start : duration
        guard time < upper, upper - lower >= 0.2 else { return nil }
        let start = Swift.max(lower, Swift.min(time, upper - 0.2))
        let end = Swift.min(upper, start + 2)
        let caption = Retimer.retime(Caption(start: start, end: end, words: []), text: text)
        insert(caption, at: index)
        return index
    }

    mutating func removeWord(_ word: Int, at index: Int) {
        guard self[index].words.indices.contains(word) else { return }
        if self[index].words.count == 1 { remove(at: index) } else { self[index].words.remove(at: word) }
    }

    /// Przenosi własne style na napisy podzielone od nowa: decyduje napis, z którego pochodzi pierwsze słowo.
    mutating func inheritStyles(from old: [Caption]) {
        for index in indices {
            guard let first = self[index].words.first else { continue }
            self[index].style = old.first { $0.words.contains(first) }?.style
        }
    }

    mutating func mergeWithNext(at index: Int) {
        guard index + 1 < count else { return }
        let next = self[index + 1]
        self[index].words += next.words
        self[index].end = next.end
        remove(at: index + 1)
    }
}
