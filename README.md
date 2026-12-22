# smokey

Natywna aplikacja na macOS, która dodaje napisy do filmów. Mowę rozpoznaje model Whisper uruchamiany na Twoim Macu. Nie ma kont, płatnych API ani telemetrii. Sieć jest potrzebna tylko do pobrania zależności przy budowaniu i modelu przy pierwszej transkrypcji.

Nazwa pochodzi od dymka: dym to *smoke*, więc dymek to *smokey*.

## Wymagania

- Mac z Apple Silicon i macOS 14 lub nowszym
- Xcode z zaakceptowaną licencją (budowane na Xcode 27.3)
- około 2 GB wolnego miejsca na model

## Uruchomienie

```bash
./build.sh
open dist/smokey.app
```

`build.sh` używa `xcodebuild` i podpisu lokalnego (ad hoc), więc konto Apple Developer nie jest potrzebne. Jeśli Xcode nie jest gotowy, skrypt buduje aplikację przez Command Line Tools.

Pierwsza transkrypcja pobiera model (1,6 GB) do `~/Library/Application Support/smokey/Models`. Potem macOS przygotowuje go pod układ w Twoim Macu, co może potrwać kilka minut. Kolejne transkrypcje działają bez internetu.

## Jak używać

1. Upuść w oknie plik MP4 lub MOV.
2. Wybierz język i kliknij **Transkrybuj**.
3. Popraw czasy na osi czasu pod filmem:
   - przeciągnij krawędź napisu, aby wydłużyć go lub skrócić; sąsiedni napis ustępuje miejsca,
   - przeciągnij środek napisu, aby przesunąć go w całości,
   - przeciągnij granicę między słowami, aby zmienić moment podświetlenia,
   - gładzikiem przewijasz i powiększasz oś (także ⌘ i kółko myszy).
4. Popraw tekst: kliknij dwukrotnie napis na liście lub na osi czasu albo naciśnij Return.
5. Wybierz jeden z czterech stylów (Latarnia, Neon, Kartka, Kino) albo ustaw własny.
6. Aby wyróżnić jedno słowo, kliknij je na osi czasu i w sekcji **Wybrane słowo** ustaw rodzaj i kolor podświetlenia. Może działać tylko w chwili wypowiadania słowa albo przez cały napis.
7. W menu **Eksportuj** wybierz MP4 z wypalonymi napisami lub SRT.

| Skrót | Działanie |
| --- | --- |
| spacja | odtwórz lub wstrzymaj (poza edycją tekstu) |
| ←, → | klatka wstecz, klatka dalej |
| Return | popraw tekst zaznaczonego napisu |
| ⌘[, ⌘] | zacznij lub zakończ napis w miejscu odtwarzania |
| ⌘B, ⌘J | podziel napis, połącz z następnym |
| ⌘O | otwórz film lub projekt |
| ⌘S | zapisz projekt (JSON) |
| ⌘E | eksportuj MP4 |
| ⇧⌘E | eksportuj SRT |
| ⌘Z, ⇧⌘Z | cofnij, ponów |

## Testy

```bash
./test.sh
```

```bash
./scripts/e2e.sh
```

`test.sh` uruchamia testy jednostkowe i testy edytora, które wysyłają mysz i klawisze do niewidocznego okna. `e2e.sh` generuje filmy z polską mową (głos „Zosia” z `say`), przepuszcza je przez transkrypcję i eksport, a potem sprawdza na klatkach, czy napisy są widoczne, dobrze położone i zgodne z podglądem. Obejmuje wideo poziome, pionowe z obrotem w metadanych, HDR oraz film bez dźwięku.

## Budowa

- `Sources/SmokeyCore`: transkrypcja, podział na napisy, przeliczanie czasów, layout, eksport, SRT i projekty
- `Sources/smokey`: interfejs SwiftUI
- `Sources/smokey-cli`: narzędzie do testów end-to-end

`CaptionLayout` i `CaptionLayers` są wspólne dla podglądu i eksportu. Eksport nakłada warstwy Core Animation na każdą klatkę samodzielnie, bo `AVVideoCompositionCoreAnimationTool` zwraca białe klatki dla źródeł HDR.

## Znane ograniczenia

- Filmy HDR są eksportowane w SDR (BT.709). Napisów w HDR nie ma.
- Wideo jest kodowane ponownie: HEVC, gdy źródło jest w HEVC lub ma bok dłuższy niż 4096 px, a w pozostałych przypadkach H.264. Dźwięk AAC jest kopiowany bez zmian, inne formaty są konwertowane do AAC.
- Eksportowana jest tylko pierwsza ścieżka wideo i pierwsza ścieżka audio. Rozdziały i pozostałe metadane nie są przenoszone.
- Wymiary nieparzyste są zmniejszane o 1 piksel, bo wymaga tego kodek.
- Whisper czasem myli rzadkie słowa i może dopisać tekst w długiej ciszy lub muzyce.
- Wczytywania modelu nie da się przerwać. Po anulowaniu kończy się w tle.
- Czasy słów po zmianie tekstu są szacowane na podstawie długości słów.
- Zmiana rozmiaru fontu nie dzieli napisów od nowa. Służy do tego przycisk **Podziel** pod listą.
- Aplikacja ma podpis lokalny. Na innym Macu Gatekeeper zablokuje pierwsze uruchomienie.
