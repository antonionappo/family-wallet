# Family Wallet – Comando rapido Apple Pay (candidato)

**Prerequisito:** la release e l'Edge Function devono essere pubblicate e verificate. La procedura è una guida di configurazione da collaudare su iPhone fisico, non un nuovo archivio Apple firmato. Non riusare i record relativi a spese reali durante il collaudo sintetico.

## 1. Attivazione personale

1. Accedi a Family Wallet con il tuo account, apri Altro → Integrazioni → Apple Pay.
2. Scegli un nome per il dispositivo (es. iPhone Antonio) e il portafoglio familiare provvisorio. Non si tratta di una mappatura delle carte: tutte le carte possono inviare e il portafoglio può essere corretto nella validazione. Lo storico validato può suggerire un altro portafoglio della stessa famiglia.
3. Tocca **Attiva dispositivo e genera token**. Copia il token appena mostrato; non salvarlo in Note condivise o nei file della coda. Copia anche l'URL API dalla stessa sezione. La credenziale è personale e scade dopo 365 giorni; per rigenerarla revoca il vecchio dispositivo e genera una nuova credenziale.
4. Apri [il comando originale](https://www.icloud.com/shortcuts/4c6373b53995451593f71ece2fc71775) oppure il comando già installato. Duplica per mantenere una copia di sicurezza. Mantieni il trigger Transazione Wallet, le proprietà Amount, Merchant, Card or Pass e CurrentDate, e le otto azioni originali, comprese le Note «Test Family Wallet». Non modificare la selezione delle carte rispetto al trigger già funzionante, salvo le automazioni che desideri attivare.

## 2. Coda persistente prima della richiesta

Aggiungi alla fine delle azioni esistenti, dopo Fine condizione. I nomi delle azioni possono variare con la versione/lingua di iOS: cerca anche i nomi inglesi fra parentesi. Le seguenti operazioni devono essere verificate nel dispositivo.

| # | Azione | Valore / variabile |
|---|---|---|
| 1 | Imposta variabile (Set Variable) | `Esercente` = proprietà Merchant del trigger originale. |
| 2 | Imposta variabile | `Carta` = Card or Pass, facoltativa, solo etichetta descrittiva. |
| 3 | Imposta variabile | `ImportoOriginale` = Amount del trigger, non il testo dell'intera notifica. |
| 4 | Ottieni numeri dall'input (Get Numbers from Input) | Input `ImportoOriginale`; verifica che l'output sia un solo numero. Imposta `ImportoNumero` sul numero ottenuto. Se Amount espone già il tipo Numero usa direttamente quello. Non usare il testo localizzato nel JSON. |
| 5 | Formatta data (Format Date) | Input CurrentDate, formato ISO 8601 (oppure formato personalizzato `yyyy-MM-dd'T'HH:mm:ssXXX` con fuso orario incluso); imposta `AcquisitaIl`. CurrentDate è l'ora di acquisizione, non la data fornita dalla banca. |
| 6 | Formatta data | Stessa data, formato personalizzato `yyyyMMddHHmmssSSS`; imposta `TimestampID`. |
| 7 | Numero casuale (Random Number) | Minimo 100000000, massimo 999999999; imposta `Casuale1`. Ripeti, impostando `Casuale2`. |
| 8 | Testo | Inserisci le tre variabili separate da trattini: `TimestampID-Casuale1-Casuale2`. Imposta `EventoID`. Generarlo una sola volta per acquisizione, mai durante il reinvio. |
| 9 | Dizionario (Dictionary) | Chiavi e tipi della tabella seguente. Imposta `Payload` sul dizionario. |
| 10 | Ottieni testo dall'input (Get Text from Input) | Input `Payload` → `JSON`. Verifica in anteprima che sia un oggetto JSON valido e non un elenco di righe. |
| 11 | Imposta nome (Set Name) | Input `JSON`, nome `EventoID.json`. |
| 12 | Salva file (Save File) | Scegli una cartella dedicata **Family Wallet Outbox** in File, preferibilmente locale Sul mio iPhone e non condivisa; disabilita Chiedi dove salvare e la sovrascrittura. Imposta `FileInCoda` sul file salvato. |

Dizionario:

| Chiave | Tipo | Valore |
|---|---|---|
| `source` | testo | `apple_pay` |
| `external_id` | testo | `EventoID` |
| `amount` | numero | `ImportoNumero` (45.04 nel JSON, non `45,04 €`) |
| `currency` | testo | `EUR` esclusivamente per pagamenti effettivamente in euro; se il trigger non consente di riconoscere la valuta in modo affidabile, non attivarlo per pagamenti in altra valuta |
| `merchant` | testo | `Esercente` |
| `card` | testo | `Carta` (solo descrizione, niente numero completo della carta) |
| `acquired_at` | testo | `AcquisitaIl` (es. `2026-12-27T12:22:00+01:00`) |

Non impostare `transaction_at` usando CurrentDate: non è disponibile una vera data bancaria nel trigger verificato. Non inviare user_id, family_id o wallet_id. Per la prova controllare il JSON con due importi sintetici (45,04 e 1.234,56); se i numeri vengono interpretati male, non attivare l'automazione fino alla correzione in iOS. Non lasciare azioni di anteprima o richieste di conferma durante il normale funzionamento.

## 3. Invio HTTPS

13. Aggiungi un'azione **Testo** contenente il tuo token, imposta variabile `TokenPersonale`. Non inserirlo nel file o nella nota.
14. **URL**: incolla l'URL copiato da Integrazioni. Imposta `Endpoint`.
15. **Ottieni contenuto dell'URL (Get Contents of URL)**: input Endpoint, metodo POST, intestazioni `Authorization` = `Bearer ` seguito da TokenPersonale, `Content-Type` = `application/json`. Corpo richiesta: **File**, seleziona FileInCoda (la serializzazione JSON già verificata). In alternativa se il corpo File non è disponibile, usa il corpo JSON con tutte le chiavi del dizionario Payload, mantenendo EventoID e ImportoNumero invariati. Verifica nelle prove che il server riceva un oggetto JSON, non multipart.
16. **Ottieni dizionario dall'input** (Get Dictionary from Input) sulla risposta HTTP. Ottieni il valore `ok` dal dizionario. Se `ok` è vero, mostra notifica «Family Wallet: acquisizione completata» e cancella esclusivamente FileInCoda. Un duplicato legittimo restituisce `ok: true` come un primo invio. Se `ok` non è vero, mostra se possibile una notifica di errore e conserva il file.
17. Se l'azione HTTP interrompe il comando per errore di rete o HTTP, le azioni successive potrebbero non eseguire: il file è stato salvato prima appositamente. Non promettere notifica in questo caso. Se il comando interrompe prima di salvare il file (es. dispositivo bloccato oppure autorizzazione File), l'acquisizione non è recuperabile dalla coda: la Nota originale è ancora un riscontro, ma non prova che l'invio sia partito.

L'API risponde con `accepted`, `duplicate`, `invalid_payload`, `invalid_token`, `invalid_wallet`, `id_conflict`, `rate_limited` oppure `internal_error`. Non reinviare con un nuovo EventoID dopo timeout. Non duplicare automaticamente una transazione da una Nota, perché la Nota originale non contiene l'identificativo persistente.

## 4. Comando separato per reinvio

Crea un comando manuale «Reinvia Family Wallet» senza trigger. Azioni: seleziona un file dalla cartella Family Wallet Outbox (o Ottieni contenuto della cartella → Ripeti con ogni elemento se desideri gestire più file); per ciascun JSON usa le azioni 13–16 con le tue credenziali, passando il file originale alla richiesta HTTP. Non generare nuovamente EventoID o la data. Se il comando si interrompe, i file rimasti possono essere riprovati; quelli già confermati dal server non vanno reinviati con un ID diverso. Evita il rinvio massivo senza prima verificare che la scelta dei file non includa altri documenti.

## 5. iPhone del coniuge

Condividi il comando originale non personalizzato (link sopra) oppure una copia del comando evoluto da cui hai prima rimosso la variabile TokenPersonale e qualsiasi valore personale. Non condividere l'automazione contenente il tuo token. Il coniuge deve accedere a Family Wallet con il proprio account, scegliere il portafoglio familiare provvisorio, generare il proprio token, impostare le proprie autorizzazioni File e creare/associare sul suo iPhone l'automazione Transazione Wallet. Un collegamento iCloud del comando non prova che il trigger personale sia stato trasferito.

## 6. Collaudo fisico da effettuare

- Evento sintetico manuale con un importo non presente nel bilancio; preferire un ambiente di test, oppure scartare il movimento di prova soltanto se approvato dal PO.
- Pagamento reale deliberato dal PO, controllo del numero di invii, dati della Nota, origine, attribuzione e stato Da validare.
- Pagamento con iPhone bloccato e autorizzazioni già concesse; verifica se il trigger esegue tutte le azioni.
- Offline: verifica che il file sia effettivamente salvato prima dell'errore; reinvio dopo ripristino della connessione e controllo idempotenza del server.
- Errore HTTP con credenziale revocata: file preservato; nuovo token e invio dello stesso file.
- Due acquisti uguali: devono acquisire ID differenti; ciascun file deve rimanere idempotente.
- Ripeti sui due iPhone con credenziali indipendenti; verifica conferma incrociata e saldo.

Questi comportamenti iOS non sono stati verificati con un dispositivo fisico nella sessione di sviluppo. L'originale va mantenuto durante il collaudo.
