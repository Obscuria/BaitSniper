# BaitSniper

Plugin per **Goonberg Terminal** (WoW Forever) che sorveglia l'asta in cerca di "esche" su consumabili, reagenti e materiali, e le compra con un tasto.

- Aggiunge la scheda **Bait Sniper** a Goonberg Terminal (sotto *Opportunities*), con lista, affare corrente e grafico a candele di Goonberg.
- Decide cosa è un affare dal **profitto netto**: commissione dell'asta, prezzo di rivendita realistico, quanto il mercato riesce ad assorbire, crolli di prezzo.
- Usa i prezzi di Goonberg (con Goonberg Data) e di AuctionMaster, e il giudizio di vendita di AuctionMaster ("Sells: very well").
- Ogni acquisto parte da una tua pressione di tasto, come richiede Blizzard.

Richiede: **Goonberg Terminal**. Consigliati: Goonberg Data, AuctionMaster + AuctionMasterData.

## Installazione con WowUp
1. WowUp → **Get Addons** → **Install from URL**.
2. Incolla `https://github.com/Obscuria/BaitSniper`.
3. Ogni nuova versione arriva come aggiornamento in WowUp.

Installazione a mano: scarica lo zip dalla pagina **Releases** ed estrai la cartella `BaitSniper` in `Interface\AddOns`.

## Uso rapido
- `/bsnipe` apre la scheda; `/bsnipe help` elenca i comandi.
- Aggiungi oggetti: shift-click o trascinamento nella casella, poi **Watch**.
- Imposta il tasto: `/bsnipe bind BUTTON4` (o Opzioni → Assegnazione tasti).
- **Start** con l'asta aperta; quando arriva un'esca premi il tasto.
- `/bsnipe settings`, `/bsnipe stats`, `/bsnipe debug`.

## Nuove versioni
Si cambia `## Version:` in `BaitSniper.toc` e si aggiunge la sezione in `CHANGELOG.md`; al push su `main` la GitHub Action crea la release con lo zip.
