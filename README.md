# HalloJens

Telefonieren mit einer freundlichen KI: ein großer Knopf, dann einfach sprechen. Native iPhone-App (SwiftUI, ab iOS 17), Stimme und Verständnis über Googles Gemini Live API.

## IPA bekommen
1. In GitHub auf **Actions** → neuester Lauf von „HalloJens bauen und testen“.
2. Unten unter **Artifacts** „HalloJens“ laden und entpacken (oder im Branch `ergebnis` direkt `HalloJens.ipa`).
3. Die Datei ist unsigniert. Beim Installieren signieren, zum Beispiel mit Feather oder SideStore.

## Einrichten
1. Kostenlosen Schlüssel erstellen: https://aistudio.google.com/apikey. **Keine Abrechnung aktivieren.**
2. App öffnen, Namen eintragen, Schlüssel einfügen, fertig.

Der Schlüssel liegt nur im Schlüsselbund des iPhones. Er gehört nie in dieses Repo.

## Kosten
| Modell | Gespräche pro Tag im kostenlosen Kontingent | Deutsch |
|---|---|---|
| Gemini Live Duplex 1 | 5 | vor allem für Englisch optimiert, Qualität kann schwanken |
| Gemini Live 1 | 20 | über 70 Sprachen |

„Automatisch“ nimmt erst Duplex 1, dann Live 1. Danach stoppt die App bis Mitternacht kalifornischer Zeit (in Deutschland meist 9 Uhr). Ob im Google-Projekt eine Abrechnung aktiv ist, kann eine App nicht erkennen. Nur ohne Abrechnung sind Kosten ausgeschlossen.

## Aufbau
- `HalloJens/Kern` – Logik ohne Oberfläche: Nachrichten, Kontingent, Persönlichkeit, Wiedergabepuffer
- `HalloJens/Dienst` – Verbindung, Ton, Gesprächssteuerung, Schlüsselbund, lokaler Speicher
- `HalloJens/Ansicht` – Bildschirme
- `TestServer` – nachgestellter Google-Server; prüft jede Nachricht gegen Googles offizielles Schema
- `Tests`, `UITests` – automatische Tests im Simulator

Offizielle Doku: https://aistudio.google.com/docs/live-api/live-interactions
