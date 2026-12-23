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

Serve macOS Sequoia. Incolla nel terminale:

```sh
curl -fsSL https://raw.githubusercontent.com/sammosna/spaceport/main/scripts/install-app.sh | bash
```

Installa l'app in `~/Applications` e la avvia al login. Concedi i permessi **Accessibilità** e **Automazione** quando macOS li chiede. Per aggiornarla usa lo stesso comando: i salvataggi restano, i permessi vanno concessi di nuovo.

<details>
<summary>Installazione a mano</summary>

1. Scarica `Spaceport.zip` dall'[ultima release](https://github.com/sammosna/spaceport/releases/latest) ed estrailo.
2. Sposta `Spaceport.app` in Applicazioni e aprila.
3. L'app non è autenticata da Apple, quindi macOS la blocca: vai in **Impostazioni di Sistema → Privacy e sicurezza** e scegli **Apri comunque**.

In questo modo non si avvia da sola al login.

</details>

<details>
<summary>Compilazione dal codice</summary>

Bastano gli strumenti da riga di comando di Xcode (`xcode-select --install`), senza Xcode:

```sh
git clone https://github.com/sammosna/spaceport.git
cd spaceport
make install
```

</details>

### Estensione Raycast

Si installa dal codice e richiede [Bun](https://bun.sh) e Node:

```sh
git clone https://github.com/sammosna/spaceport.git
cd spaceport/raycast
bun install
bun run release
```

### Disinstallazione

```sh
curl -fsSL https://raw.githubusercontent.com/sammosna/spaceport/main/scripts/uninstall.sh | bash
```

I salvataggi restano in `~/Library/Application Support/Spaceport`.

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
