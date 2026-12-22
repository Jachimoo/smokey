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
3. Wszystko poprawiasz na osi czasu pod filmem:
   - **tekst:** kliknij dwukrotnie napis albo pojedyncze słowo i pisz. Tab przechodzi do następnego napisu, Return kończy, Esc cofa zmiany,
   - **długość:** przeciągnij krawędź napisu; sąsiedni napis ustępuje miejsca,
   - **położenie:** przeciągnij środek napisu,
   - **moment podświetlenia:** przeciągnij granicę między słowami,
   - **cięcie:** ustaw głowicę i naciśnij B; napis dzieli się na najbliższej granicy słów,
   - **nowy napis:** kliknij dwukrotnie puste miejsce na torze napisów,
   - **usuwanie:** zaznacz napis lub słowo i naciśnij Backspace.
4. Gładzikiem przewijasz i powiększasz oś (także ⌘ i kółko myszy). Przycisk **Podział…** ustala, ile słów i linii ma mieć jeden napis.
5. Wybierz jeden z czterech stylów (Latarnia, Neon, Kartka, Kino) albo ustaw własny. Przełącznik nad stylami decyduje, czy zmieniasz **Cały film**, czy tylko **Ten napis**. Napis z własnym stylem ma na osi znak palety.
6. Aby wyróżnić jedno słowo, kliknij je na osi czasu i w sekcji **Wybrane słowo** ustaw rodzaj i kolor podświetlenia. Może działać tylko w chwili wypowiadania słowa albo przez cały napis.
7. W menu **Eksportuj** wybierz MP4 z wypalonymi napisami lub SRT.

| Skrót | Działanie |
| --- | --- |
| spacja | odtwórz lub wstrzymaj (poza edycją tekstu) |
| ←, → | klatka wstecz, klatka dalej |
| ↑, ↓ | poprzedni, następny napis |
| Return | popraw tekst zaznaczonego napisu lub słowa |
| B lub ⌘B | przetnij napis przy głowicy |
| Backspace | usuń zaznaczone słowo lub napis |
| ⌘N | dodaj napis przy głowicy |
| ⌘J | połącz z następnym |
| ⌘[, ⌘] | zacznij lub zakończ napis w miejscu odtwarzania |
| Esc | odznacz |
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
- Zmiana rozmiaru fontu nie dzieli napisów od nowa. Służy do tego **Podział…** nad osią czasu.
- Aplikacja ma podpis lokalny. Na innym Macu Gatekeeper zablokuje pierwsze uruchomienie.
