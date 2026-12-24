# Próba aplikacji na iPhonie

Aplikacja była dotąd budowana i sprawdzana tylko automatycznie, w symulatorze na GitHubie. Ta lista mówi, co trzeba
sprawdzić ręką na telefonie. Całość to około półtorej godziny; można ją podzielić na części. Najważniejsze są
**A–D**, reszta może poczekać. Część **I** to jedna noc bez wylogowania.

**Jak wypełniać.** W kolumnie „Wynik” wpisz jedno z trzech: **zaliczone**, **nie zaliczone** albo **pominięte**. Gdy coś
jest nie tak, dopisz w „Uwagi” numer kroku i jedno zdanie, co się stało. Na końcu jest krótki wzór do wklejenia na czat.
Zdjęcie ekranu bardzo pomaga. Błąd można też wysłać z aplikacji: Ustawienia → Zgłoś problem.

## Przygotowanie

1. **Aplikacja próbna.** Na GitHubie w repozytorium LisekMovie-iOS otwórz *Actions* → *CI* → najnowszy zielony przebieg
   gałęzi `faza-49-k` → na dole *Artifacts* → `LisekMovie-unsigned-ipa`. Trzeba być zalogowanym na GitHubie. Rozpakuj
   zip; w środku jest plik `.ipa`.
2. **Instalacja.** Podłącz iPhone'a kablem, otwórz [Sideloadly](https://sideloadly.io), przeciągnij plik `.ipa`, podaj swój
   Apple ID, *Start*. Potem na telefonie: Ustawienia → Ogólne → VPN i zarządzanie urządzeniem → zaufaj swojemu Apple ID,
   oraz Ustawienia → Prywatność i ochrona → Tryb programisty → włącz. Dokładniej: README, „Install on an iPhone”.
   Darmowe Apple ID wystarcza na 7 dni, potem instaluje się jeszcze raz.
3. iPhone z iOS 16 lub nowszym i serwer w tej samej sieci Wi-Fi.
4. Na serwerze: film MP4, film MKV z napisami w pliku i z osobnym plikiem `.srt`, serial z dwoma odcinkami, album MP3,
   album FLAC, audiobook, EPUB, PDF, komiks CBZ i, jeśli są, kanały telewizji. Do tego drugie konto do wspólnego oglądania
   i konto administratora do części z panelem. Czego nie ma, przy tym wpisz „pominięte”.

## A. Serwer i logowanie
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| A1 | Otwórz aplikację pierwszy raz i dodaj serwer. | Telefon pyta o zgodę na sieć lokalną. Po zgodzie serwer pojawia się w „Znalezione w Twojej sieci”. | | |
| A2 | Wyłącz tę zgodę (ustawienia iPhone'a → Prywatność i ochrona → Sieć lokalna) i wróć do dodawania serwera. | Serwera nie ma na liście, ale pole adresu nadal jest. Potem włącz zgodę z powrotem. | | |
| A3 | Wpisz adres serwera bez portu, np. `192.168.1.20`. | Serwer zostaje dodany. | | |
| A4 | Zaloguj się hasłem, wyloguj się i zaloguj kodem albo kodem QR. | Oba sposoby działają; po zatwierdzeniu kodu telefon loguje się sam. | | |
| A5 | Wpisz kilka razy pod rząd złe hasło. | Widać odliczanie, a przycisk jest zablokowany do jego końca. | | |
| A6 | Zaloguj się na konto z wymuszoną zmianą hasła. | Aplikacja prosi o nowe hasło i wpuszcza dalej. | | |

## B. Filmy i seriale
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| B1 | Włącz film MP4, potem film MKV. | W obu jest obraz i dźwięk. | | |
| B2 | Przeciągnij palcem po pasku. | Nad paskiem widać miniatury, film przeskakuje w wybrane miejsce. | | |
| B3 | Zamknij film w połowie i otwórz go ponownie. | Wznawia się w tym samym miejscu, a na stronie głównej jest w „Oglądaj dalej”. | | |
| B4 | Obejrzyj końcówkę odcinka serialu. | Następny odcinek włącza się sam. | | |
| B5 | W trakcie filmu wyłącz Wi-Fi na 10 sekund i włącz. | Film wraca sam. | | |
| B6 | Obróć telefon, naciśnij wypełnienie ekranu, podłącz słuchawki, odbierz połączenie. | Nic nie znika; po rozmowie da się oglądać dalej. | | |
| B7 | Ustawienia → „Odtwarzacz systemowy”, włącz film, potem wyłącz to ustawienie. | Film gra w odtwarzaczu Apple; po wyłączeniu wraca własny. | | |

### Dźwięk i napisy
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| BN1 | W filmie z kilkoma ścieżkami dźwięku otwórz „Dźwięk i napisy” i wybierz inną. | Film rusza od tego samego miejsca w wybranym języku. | | |
| BN2 | Wybierz napisy z osobnego pliku (`.srt`). | Pokazują się nad dolną krawędzią, równo z mową. Polskie litery są poprawne. | | |
| BN3 | Przewiń film, potem zatrzymaj go na chwilę. | Napisy pasują do nowego miejsca. | | |
| BN4 | Zamknij film i włącz inny z napisami w tym samym języku. | Ten język włącza się sam. | | |
| BN5 | Wybierz „Wyłączone” i włącz film, który ma napisy wymuszone (np. tłumaczenie obcych dialogów). | Pokazują się tylko napisy wymuszone w języku dźwięku. | | |
| BN6 | Wybierz napisy obrazkowe (PGS lub VobSub), jeśli film takie ma. | Film rusza ponownie z napisami w obrazie. To obciąża serwer, więc start może potrwać. | | |

### Obraz w obrazie
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| BO1 | W trakcie filmu naciśnij przycisk „Obraz w obrazie”. | Film przechodzi do małego okna, a aplikacji można używać dalej. | | |
| BO2 | Wróć do pełnego ekranu przyciskiem w małym oknie. | Odtwarzacz otwiera się w tym samym miejscu filmu. | | |
| BO3 | W trakcie filmu wyjdź do ekranu początkowego telefonu. | Film gra dalej w małym oknie. | | |
| BO4 | Zamknij małe okno krzyżykiem i otwórz film jeszcze raz. | Film stoi; miejsce jest zapamiętane. | | |
| BO5 | Gdy film gra w małym oknie, włącz muzykę w aplikacji. | Film się zamyka, słychać tylko muzykę. | | |

Napisy z osobnych plików rysuje aplikacja, więc w małym oknie, na AirPlay i w odtwarzaczu systemowym ich nie widać. To
znane ograniczenie, nie błąd.

### Znaczniki przy filmach
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| BZ1 | Na serwerze przenieś plik jednego filmu w inne miejsce i poczekaj, aż panel pokaże, że go brakuje. Otwórz aplikację ponownie. | Na okładce jest „Niedostępne”, a na stronie filmu nie da się nacisnąć odtwarzania ani pobierania. | | |
| BZ2 | Przywróć plik i odczekaj do 5 minut. | Znacznik znika, film da się włączyć. | | |
| BZ3 | Podmień plik filmu na inny (np. lepszej jakości). | Na okładce jest „Zreuploadowano”. | | |

## C. Pobieranie
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| C1 | Pobierz film MP4 i zamknij aplikację w trakcie. | Pobieranie idzie dalej. | | |
| C2 | Otwórz stronę filmu MKV lub AVI. | Zamiast pobierania jest przekreślony telefon i tekst „Nie można pobrać: ten format nie otworzy się na iPhonie (MKV)”. | | |
| C3 | Włącz tryb samolotowy i odtwórz pobrany film. Potem wyłącz tryb samolotowy. | Film gra bez sieci; miejsce trafia na serwer po powrocie sieci. | | |
| C4 | Usuń pobrany film. | Znika z listy i zwalnia miejsce. | | |

## D. Wspólne oglądanie
Potrzebne jest drugie urządzenie z drugim kontem: komputer, Android albo przeglądarka.

| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| D1 | Na stronie filmu naciśnij „Oglądaj z innymi”. Przy odcinku przytrzymaj go palcem i wybierz to samo. | Widać kod pokoju i przycisk „Wyślij link”. | | |
| D2 | Na drugim urządzeniu dołącz kodem, a na iPhonie naciśnij „Zacznij oglądać”. | Oba urządzenia grają w tym samym momencie (różnica do ok. 1 sekundy). Nad filmem widać pokój i kto w nim jest. | | |
| D3 | Pauza na iPhonie, wznowienie na drugim urządzeniu. | Oba stają i ruszają razem; widać, kto to zrobił. | | |
| D4 | Przewiń na drugim urządzeniu o kilka minut. | iPhone przeskakuje w to samo miejsce. | | |
| D5 | Wyjdź na iPhonie do ekranu początkowego i wróć. | Drugie urządzenie nie staje. Po powrocie iPhone dogania pokój. | | |
| D6 | Odwrotnie: otwórz pokój na drugim urządzeniu. Na iPhonie na stronie głównej naciśnij ikonę dwóch osób i wpisz kod albo wklej link. | iPhone otwiera ten sam film w tym samym miejscu. | | |
| D7 | Zamknij film na iPhonie. | Drugie urządzenie ogląda dalej bez przeszkód. | | |

## E. Polecenia z panelu administratora
W przeglądarce na innym urządzeniu zaloguj się na konto administratora: **Panel administratora → Panel główny → Teraz
online**. Na liście powinno być widać testowane urządzenie. Aplikacja na iPhonie musi być na ekranie: w tle iPhone przerywa połączenie.

| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| E1 | Włącz film na urządzeniu. W panelu naciśnij **Pauza**. | Film staje w ciągu 1–2 sekund, panel pisze „Wykonano”. | | |
| E2 | **Wznów** | Film gra dalej od tego samego miejsca. | | |
| E3 | **+30 s**, potem **-30 s** | Film przeskakuje do przodu, potem wraca. | | |
| E4 | **Wiadomość**: tytuł, treść, czas 10 s, wyślij | Wiadomość pojawia się na filmie i znika sama po 10 sekundach. | | |
| E5 | **Wiadomość** z rodzajem „Ostrzeżenie”, „Do zamknięcia przez użytkownika” i „Wstrzymaj wideo na czas wiadomości” | Film staje, wiadomość czeka na OK. Po OK film gra dalej. | | |
| E6 | **Zatrzymaj** | Odtwarzacz się zamyka. Ponowne włączenie filmu proponuje to samo miejsce. | | |
| E7 | Otwórz dowolny film (samą stronę) i naciśnij **Do menu głównego** | Aplikacja wraca na stronę główną. | | |
| E8 | **Odśwież aplikację** | Strona wczytuje się od nowa, bez wylogowania. | | |
| E9 | Gdy nic nie gra, naciśnij **Pauza** (jeśli panel pozwala) | Nic złego się nie dzieje; panel mówi, że nic nie gra. | | |

## F. Muzyka i audiobooki
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| F1 | Włącz album MP3, potem FLAC, i zablokuj ekran. | Muzyka gra dalej; przyciski na ekranie blokady działają. | | |
| F2 | Sprawdź kolejkę, powtarzanie, losowanie, polubienie i playlistę. | Działają i widać je też w przeglądarce. | | |
| F3 | Włącz audiobook: rozdziały, prędkość, zakładka, wyłącznik czasowy. | Działają. Po ponownym otwarciu książka gra od tego samego miejsca. | | |
| F4 | Włącz film, gdy gra muzyka. | Muzyka się zatrzymuje. | | |

## G. Książki
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| G1 | Otwórz EPUB; zmień kolory i wielkość tekstu, użyj spisu treści i zakładki. | Wszystko działa, po ponownym otwarciu jesteś w tym samym miejscu. | | |
| G2 | Otwórz PDF i komiks, powiększ palcami; w komiksie włącz czytanie od prawej do lewej. | Strony są ostre, kolejność się zmienia. | | |
| G3 | Otwórz tę samą książkę w przeglądarce. | Otwiera się tam, gdzie skończyłeś na telefonie, i na odwrót. | | |

## H. Telewizja, wygląd i dostępność
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| H1 | Włącz kanał, zmień na następny i poprzedni. | Kanały grają; na liście widać, co teraz leci. | | |
| H2 | Wstrzymaj kanał na ponad minutę i wznów. | Kanał gra dalej. | | |
| H3 | W ustawieniach iPhone'a włącz największy tekst i przejrzyj aplikację. | Teksty mieszczą się, przyciski nie znikają. | | |
| H4 | Włącz VoiceOver i przejdź odtwarzacz, stronę filmu i listę kanałów. | Każdy przycisk ma zrozumiałą nazwę. | | |
| H5 | Przełącz język aplikacji na angielski i z powrotem. | Wszystkie teksty się zmieniają. | | |

## I. Jedna noc bez wylogowania
| Krok | Zrób | Powinno się stać | Wynik | Uwagi |
|---|---|---|---|---|
| I1 | Zostaw aplikację zalogowaną, nie używaj jej ponad godzinę, potem włącz film. | Gra od razu, bez logowania. | | |
| I2 | To samo po całej nocy. | Nadal zalogowana. | | |

## Wzór wyników do wklejenia na czat

Skopiuj, uzupełnij i wklej. Wystarczy wpisać „zaliczone” przy całej części, a szczegóły tylko przy tym, co nie wyszło.

```
PRÓBA: iPhone
Data:
Urządzenie i wersja systemu:
Wersja aplikacji (numer przebiegu CI albo commit):
Serwer (wersja):

Część                             | Wynik (zaliczone / nie zaliczone / pominięte)
----------------------------------|----------------------------------------------
A. Serwer i logowanie             | 
B. Filmy i seriale                | 
BN. Dźwięk i napisy               | 
BO. Obraz w obrazie               | 
BZ. Znaczniki przy filmach        | 
C. Pobieranie                     | 
D. Wspólne oglądanie              | 
E. Polecenia z panelu             | 
F. Muzyka i audiobooki            | 
G. Książki                        | 
H. Telewizja, wygląd, dostępność  | 
I. Jedna noc bez wylogowania      | 

Co nie wyszło (krok, co zrobiłem, co się stało, czy powtarza się za każdym razem):
1.
2.

Inne uwagi (wygląd, szybkość, niejasne teksty):
```
