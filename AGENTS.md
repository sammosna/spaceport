# Spaceport

App macOS da barra dei menu che dà nome e colore agli spazi virtuali (Mission Control), ne salva il contenuto e lo ripristina. Include un'estensione Raycast.

È una versione personale di [Jyc323/Spaceport](https://github.com/Jyc323/Spaceport) (MIT), a partire dal commit `04650eb`, sviluppata su `main`. `README.md` descrive questa versione; `CHANGELOG.md` e `README.zh-CN.md` sono dell'originale e non descrivono le aggiunte.

## Ambiente

- Uso principale: macOS Sequoia (15), Apple Silicon, un monitor. Da macOS 26 in poi varie parti non funzionano (vedi "Trappole").
- App: Swift 5 e AppKit, nessuna dipendenza, **senza Xcode**: bastano i Command Line Tools. Non introdurre SwiftUI, storyboard o pacchetti.
- Estensione: TypeScript e React, **sempre Bun**, mai npm. Il comando `ray` gira comunque su Node.
- Shell dell'utente: Fish. I comandi da incollare devono funzionare anche lì.

## Comandi

```sh
# App, dalla radice
make install     # compila, installa in ~/Applications e riavvia (LaunchAgent local.spaceport)
make logs        # ~/Library/Logs/Spaceport.log
make build       # solo compilazione in build/
make release V=0.2.0   # compila e pubblica la release su GitHub

# Estensione, da raycast/
bun install
bun run dev      # sviluppo
bun run release  # versione definitiva in ~/.config/raycast/extensions/spaceport
bunx tsc --noEmit
```

La firma è ad hoc e cambia a ogni compilazione, quindi i permessi concessi non valgono più: `install-app.sh` li azzera e macOS li richiede.

Non ci sono test automatici: dopo una modifica verifica che compili senza avvisi e prova sul Mac (vedi "Prove manuali").

## Pubblicazione

- `origin` è OneDev. Un job copia **solo `main`**, non i tag, su [GitHub](https://github.com/sammosna/spaceport) (`.onedev-buildspec.yml`, `.mirror/sync.sh`).
- `make release` compila in locale (Apple Silicon e Intel), invia a OneDev, aspetta che il commit sia su GitHub e lì crea la release con `gh`. Non si usano i runner macOS di GitHub.
- Il file della release deve chiamarsi `Spaceport.zip`: `install-app.sh` lo scarica da `releases/latest`.
- L'app non è autenticata da Apple. Scaricata con `curl` non viene messa in quarantena; dal browser sì.

## Mappa del codice

`Sources/Spaceport/`:

| File | Responsabilità |
|---|---|
| `main.swift` | `AppDelegate`: collega tutto. Menu, timer, salvataggio, ripristino, azioni richieste da Raycast (`handle`) |
| `Support.swift` | `Config` (tempi e bundle ID), `log`, `L()`, processi, AppleScript, `Geometry` |
| `Template.swift` | Modello dei dati e `TemplateStore` (JSON) |
| `Spaces.swift` | API private degli spazi, identificativi, `WindowList` (finestre visibili) |
| `AX.swift` | Accessibilità: posizione, titolo, documento, voce di menu "Nuova finestra" |
| `Capture.swift` | Legge lo spazio corrente e produce `[WindowEntry]` |
| `Restore.swift` | Riapre le finestre di un salvataggio |
| `Editors.swift` | Comandi "nuova finestra" di Zed, Sublime e VS Code; progetti di Zed dal suo SQLite |
| `EmptySpaces.swift` | Riconosce uno spazio in cui sono state chiuse tutte le finestre |
| `NameOverlay.swift` | Etichetta al centro della barra dei menu |
| `TagPopover.swift` | Popover su due righe (colori, nome); funzione `padded` |
| `SpaceColor.swift` | Palette e contrasto del testo |
| `MissionControl.swift` | Nomi sotto gli spazi in Mission Control; `BarReadiness` decide quando mostrarli |
| `MissionControlSignals.swift` | Riconosce il gesto verticale del trackpad |
| `ManagerWindow.swift` | Finestra "Gestione spazi" |
| `SpaceSwitcher.swift` | Passa a uno spazio |
| `ControlServer.swift` | Socket Unix per Raycast |

`raycast/src/`: `client.ts` (protocollo), `spaces.tsx` (lista), `previous-space.ts`, `save-space.ts`.

## Dati

In `~/Library/Application Support/Spaceport/`: `templates.json` e `spaceport.sock`.

- **Salvataggio** (`Template`): nome, colore, finestre dalla più in fondo alla più in primo piano.
- **Finestra** (`WindowEntry`): app, posizione relativa (0–1) e, secondo l'app, `urls`, `terminalTabs`, `directory`, `document` o `project`.
- **Per spazio**: `spaceNames`, `spaceColors`, `spaceTemplates` (collegamento al salvataggio). `previous` serve per annullare l'ultimo aggiornamento.
- Uno spazio è identificato dall'UUID di sistema. La prima scrivania di un monitor non ne ha uno: usa `prima:<monitor>`.

I campi nuovi devono essere **opzionali**, altrimenti i salvataggi esistenti non si leggono più. Se un campo descrive il contenuto della finestra, aggiungilo a `contentSignature`.

## Comportamenti voluti

- **Etichetta**: clic sul nome = popover; clic sul pallino giallo = aggiorna il salvataggio.
- **Pallino giallo**: lo spazio è diverso dal salvataggio. Posizione delle finestre e pannello selezionato non contano. Controllo ogni 5 s, solo sullo spazio visibile, sospeso dopo 2 minuti di inattività.
- **Spazio svuotato**: perde nome, colore e collegamento; il salvataggio resta. Non succede se le finestre sono minimizzate o nascoste, o se lo spazio non ne ha mai avute.
- **Ripristino**: agisce nello spazio corrente. Uno spazio senza nome prende nome e colore del salvataggio.
- **SSH**: in iTerm2 si salva il comando `ssh` solo se lanciato da una shell e senza caratteri speciali. Altri processi non si rilanciano.
- **Mission Control**: l'etichetta svanisce all'inizio del gesto; i nomi compaiono solo a barra ferma.

## Regole da non rompere

- **Dati parziali**: se un'app non risponde, `Capture.Result.complete` è falso e il salvataggio esistente **non va sovrascritto**.
- **Abbinare le finestre per numero** (`kCGWindowNumber`, uguale all'id AppleScript di Safari, iTerm2 e Terminale), mai per posizione: molte finestre hanno la stessa dimensione in spazi diversi.
- **Mai premere ⌘N** per aprire una finestra: in molte app crea un elemento. Si cerca la voce "Nuova finestra" (`isNewWindowTitle`).
- **Non spostare finestre tra spazi**: macOS non lo permette senza disattivare SIP.
- **Etichetta per spazio**: ogni pannello di `NameOverlay` appartiene a uno spazio, quindi niente `canJoinAllSpaces`. Così scorre via con la transizione, di cui macOS segnala solo la fine.
- **Non sostituire la vista dell'etichetta** mentre il popover è aperto: è agganciato lì e si chiuderebbe.
- **AppleScript** gira sul thread principale: usare `with timeout` e testi passati da `appleScriptString`.
- **Raycast**: per le azioni che chiudono la finestra usare `runDetached`. Prima si consegna la richiesta, poi si chiude, perché Raycast può terminare il comando.
- **API private** nuove: cercarle a runtime con `dlsym` e prevedere che manchino.

## Aggiungere cose

- **Supporto a un'app**: se espone `AXDocument` funziona già. Altrimenti aggiungi la lettura in `Capture`, l'apertura in `Restore` e, se serve un comando per la nuova finestra, una riga in `Editors.commands`.
- **Azione per Raycast**: aggiungi un `case` in `handle` (`main.swift`), i campi in `ControlRequest`/`ControlResponse` e il tipo `Request` in `client.ts`.
- **Protocollo**: una riga JSON per richiesta e una per risposta. Con `detached: true` l'app conferma subito, agisce dopo 0,15 s e mostra da sola gli errori.

## Trappole

- Un tempo troppo basso in `Config.bar*` fa lampeggiare i nomi in Mission Control: la notifica del Dock arriva in ritardo sull'animazione.
- `NSStackView.edgeInsets` può non contare in `fittingSize`: usare `padded`.
- Un cast diretto da `editor.delegate` a una classe privata fallisce sempre: passare da `AnyObject`.
- Lo swipe simulato di `SpaceSwitcher` funziona fino a macOS 26. Da macOS 27 il Dock ignora questi eventi; resta il ripiego con Mission Control.
- Da macOS 26 i pulsanti di Mission Control non sono più nell'albero di Accessibilità del Dock: nomi e ripiego smettono di funzionare.
- Da macOS 27 il Finder non espone più `AXDocument`.
- Safari non permette di scegliere il profilo delle nuove finestre.
- I pannelli non visibili del Finder non vengono salvati.

## Stile

- Interfaccia, commenti e log in italiano. I commenti in cinese sono dell'originale: si possono tradurre quando si tocca quel codice.
- Testi visibili tramite `L("cinese", "italiano")`; il cinese può restare vuoto solo per testi secondari.
- Commenti solo per spiegare il perché. Niente astrazioni o dipendenze non necessarie.
- TypeScript: 2 spazi, doppi apici, punto e virgola, niente virgole finali, `x => x`.
- Nei commit non aggiungere la riga `Co-Authored-By: Claude`.

## Prove manuali

1. Salva uno spazio con Safari, iTerm2 e Finder; ripristinalo in una scrivania vuota.
2. Cambia un link o una cartella: entro 5 s compare il pallino; cliccalo e sparisce.
3. Minimizza tutto: il nome resta. Chiudi tutto: il nome sparisce.
4. Apri, espandi e chiudi Mission Control: nessun lampeggio.
5. Da Raycast: vai a uno spazio, torna al precedente, salva.
