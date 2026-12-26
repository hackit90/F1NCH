# F1NCH für macOS

Mit F1NCH siehst du in der Menüleiste, wie stark dein Mac ausgelastet ist. Im Dashboard kannst du eine Lastspitze untersuchen, Sensorwerte vergleichen und prüfen, welche Apps auf eingehende Verbindungen warten.

**[F1NCH 5.3 herunterladen](https://github.com/hackit90/F1NCH/releases/download/v5.3/F1NCH-5.3-universal.dmg)** · [Release und Prüfsumme](https://github.com/hackit90/F1NCH/releases/tag/v5.3) · [English](README.md)

Für Apple Silicon und Intel ab macOS 13. Die folgenden Menünamen entsprechen der englischen Oberfläche.

## Installieren und starten

1. Lade das DMG und [SHA256SUMS.txt](https://github.com/hackit90/F1NCH/releases/download/v5.3/SHA256SUMS.txt) in denselben Ordner. Du brauchst dafür kein GitHub-Konto. Öffne dort ein Terminal und führe `shasum -a 256 -c SHA256SUMS.txt` aus. Fahre nur fort, wenn `F1NCH-5.3-universal.dmg: OK` erscheint.
2. Beende eine laufende Kopie von F1NCH, Fluxfinch oder Studio Gauge. Öffne das DMG und ziehe **F1NCH** in den Programme-Ordner. Verwende bei einem Update denselben Ordner wie bisher.
3. Wirf das Image aus und öffne die App aus dem Programme-Ordner. Der Download ist ad hoc signiert und von Apple nicht notarisiert. Falls macOS ihn blockiert, lies [Apples Hinweise](https://support.apple.com/de-ch/102445).

Ein Klick auf einen Messwert in der Menüleiste öffnet die kompakte Ansicht. Mit Umschalt-Klick springst du zur passenden Dashboard-Seite. Ein Rechtsklick öffnet die Einstellungen. **Monitor → Start at Login** aktiviert bei Bedarf den automatischen Start.

Beim Schliessen des Fensters läuft die Anzeige in der Menüleiste weiter. Mit **Quit F1NCH** beendest du die App.

## Die wichtigsten Handgriffe

| Ziel | So geht’s |
| --- | --- |
| Eine Lastspitze erklären | Öffne **Overview** mit ⌘1 und wähle **Peaks**. Vergleiche **Pinned** mit **Live**. Mit den Pfeiltasten wechselst du den Zeitpunkt, mit Esc kehrst du zur Live-Ansicht zurück. |
| CPU und Speicher prüfen | **Compute** (⌘2) zeigt die einzelnen Kerne und die Speichernutzung. Unter **Processes** (⌘5) suchst du mit ⌘F nach einem Namen oder mit `#423` gezielt nach einer Prozess-ID. |
| Temperaturen vergleichen | Öffne **Sensors** (⌘4), wähle **Reset range** und starte deine Anwendung. Vergleiche danach **Current**, **Min** und **Max**. **Inferred unit** kennzeichnet eine geschätzte Einheit. |
| Ein Netzwerkproblem eingrenzen | Unter **Network → Connection** (⌘6) wählst du die Schnittstelle. Mit **More counters** siehst du unter anderem verworfene Pakete. Vergleiche zwei Messzeitpunkte derselben Schnittstelle. |
| Die Verbindung testen | **Diagnostics → Test gateway** prüft den lokalen Router. **Speed Test** (⇧⌘T) startet erst auf Knopfdruck. Ein vollständiger Test überträgt bis zu 242,1 MB Nutzdaten über Cloudflare. |

![Beispiel für die Sensoransicht mit Messbereichen und gekennzeichneten Einheiten](F1NCH/Previews/Sensors.png)

## Eingehende Verbindungen beobachten

Öffne **Network → Incoming** mit **⇧⌘I**. Die Ansicht liest den Firewall-Status auch bei ausgeschalteter Überwachung. Erst mit **Monitor** fragt F1NCH alle zwei Sekunden die sichtbaren TCP-Verbindungen ab.

- **Listening** zeigt lokale Ports, auf denen ein Prozess auf Verbindungen wartet. Ob der Port von aussen erreichbar ist, bleibt offen.
- **Likely inbound** bedeutet, dass eine Verbindung zu einem passenden offenen Port desselben Prozesses gehört. Die Richtung ist abgeleitet. Kurze Verbindungen können fehlen.
- **New** kennzeichnet aktive Verbindungen oder Ports, die seit der ersten Prüfung hinzugekommen sind. **Include localhost** blendet auch Verbindungen innerhalb des Macs ein.

Sobald die Ansicht verborgen ist, hält die Abfrage an und die Liste wird geleert. F1NCH speichert keinen Verbindungsverlauf.

### Eine App sperren und die Sperre zurücknehmen

1. Wähle einen Eintrag und klicke auf **Block App…**. Ohne ausgewählte Zeile kannst du über **Block an App…** eine installierte App wählen.
2. Prüfe den Pfad und merke dir, ob für diese App bereits eine Erlaubnis bestand. Bestätige die Regel mit Administratorrechten. Die Sperre gilt für die ganze App über alle Ports und Benutzer hinweg. Bestehende Sitzungen können weiterlaufen.
3. Mit **Undo Block…** stellst du vor dem Schliessen des Dashboards den vorherigen Zustand wieder her. Später öffnest du **Systemeinstellungen → Netzwerk → Firewall → Optionen**. Stelle die vorherige Erlaubnis wieder her. Gab es zuvor keine Regel, entferne nur den von F1NCH hinzugefügten Eintrag.

**Eine Sperre bleibt aktiv, wenn du die Überwachung ausschaltest.** Ist die Firewall aus, ist die globale Sperre aktiv oder kann F1NCH die Regeln nicht prüfen, bleiben Änderungen deaktiviert. Unterstützt werden Hauptprogramme von Drittanbietern im Programme-Ordner. **Quit App…** fordert die ganze App zum Beenden auf. Sichere vorher deine Arbeit.

## Datenschutz und weitere Hilfe

Die Messhistorie bleibt lokal. **Monitor → Export History…** (⌘E) exportiert bis zu 24 Stunden als CSV. **Copy connection JSON** kann WLAN-Namen, IP-Adressen und DNS-Server enthalten. Prüfe solche Ausgaben vor dem Teilen. Alle Vorschaubilder zeigen Beispieldaten.

[Handbuch](F1NCH/README.md) · [Terminalbefehle](F1NCH/CLI.md) · [Tests und Grenzen von 5.3](F1NCH/Validation-5.3.md) · [Lizenz](LICENSE)
