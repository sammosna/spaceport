<div align="center">

<img src="raycast/assets/icon.png" width="96" alt="">

# Spaceport

**Dai un nome e un colore agli spazi di macOS, salvali e riaprili come li avevi lasciati.**

</div>

![Etichetta "Portfolio" al centro della barra dei menu, con il popover per cambiare nome e colore](docs/images/etichetta.png)

Versione personale di [Jyc323/Spaceport](https://github.com/Jyc323/Spaceport), estesa per Safari, iTerm2, Finder e Raycast. Le immagini sono illustrazioni.

## Cosa fa

### Salva e ripristina uno spazio

![Uno spazio con Safari, iTerm2, Finder e Zed viene salvato, chiuso e poi riaperto uguale](docs/images/salva-ripristina.png)

| App | Cosa torna |
|---|---|
| Safari, Chrome, Edge, Brave | Tutti i pannelli |
| iTerm2 | Pannelli, cartelle e connessioni SSH |
| Terminale | La cartella |
| Finder | La cartella di ogni finestra |
| Zed | Il progetto |
| App con documenti | Il file aperto |
| Altre app | La finestra, al suo posto |

### Ti dice dove sei

Il nome dello spazio è sempre al centro della barra dei menu.

- **Clic sul nome:** cambi nome e colore.
- **Pallino giallo:** qualcosa è cambiato rispetto al salvataggio. Cliccalo per aggiornarlo.
- **Spazio svuotato:** se chiudi tutte le finestre il nome sparisce, ma il salvataggio resta.

### Mostra i nomi in Mission Control

![I nomi colorati compaiono sotto le miniature degli spazi in Mission Control](docs/images/mission-control.png)

### Si usa da Raycast

![Elenco degli spazi e dei salvataggi in Raycast](docs/images/raycast.png)

- **Spazi:** cerca uno spazio e premi Invio per andarci.
- **Spazio precedente:** torna all'ultimo in cui eri.
- **Salva spazio:** salva o aggiorna quello corrente.

## Installazione

Servono macOS Sequoia e gli strumenti da riga di comando di Xcode (`xcode-select --install`). Xcode non serve.

```sh
make install
```

Al primo avvio concedi i permessi **Accessibilità** e **Automazione**.

Per l'estensione Raycast servono anche [Bun](https://bun.sh) e Node:

```sh
cd raycast
bun install
bun run release
```

<details>
<summary>Aggiornare l'app</summary>

A ogni compilazione cambia la firma, quindi i permessi vanno concessi di nuovo:

```sh
tccutil reset Accessibility local.spaceport
tccutil reset AppleEvents local.spaceport
make install
```

</details>

Per rimuoverla usa `make uninstall`: i salvataggi restano.

## Primi passi

1. Dall'icona nella barra dei menu scegli **Salva questo spazio…** e dagli un nome.
2. Chiudi le finestre.
3. In uno spazio vuoto scegli **Ripristina qui**.

Nomi, colori e salvataggi si gestiscono anche da **Gestisci spazi…**.

## Limiti

- Salva e ripristina uno spazio alla volta, quello in cui ti trovi.
- Le app a finestra singola già aperte in un altro spazio vanno spostate a mano.
- I processi del terminale, come un server di sviluppo, non ripartono.
- Del Finder salva solo il pannello visibile di ogni finestra.
- Da macOS 26 alcune funzioni, come i nomi in Mission Control, non sono disponibili.

## Privacy

Nessun accesso alla rete. I dati, indirizzi delle pagine compresi, restano in chiaro in `~/Library/Application Support/Spaceport/templates.json`.

## Rispetto all'originale

Di Spaceport restano la base, il salvataggio dei browser Chromium e del Terminale. Qui sono stati aggiunti:

- Safari, iTerm2 con SSH, Finder, documenti e progetti di Zed
- etichetta colorata con popover, avviso delle modifiche e annullamento dell'ultimo aggiornamento
- nomi in Mission Control
- finestra di gestione
- estensione Raycast
- riconoscimento più affidabile delle finestre e interfaccia in italiano

Per modificare il codice parti da [AGENTS.md](AGENTS.md).

## Licenza

[MIT](LICENSE), come il progetto originale.
