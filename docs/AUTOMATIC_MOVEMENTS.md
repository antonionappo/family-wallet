# Family Wallet – integrazione movimenti automatici

Baseline: `de3094dd9f44e58aa6610004734e75e8a2f5f9a1`. Supabase: `agygglvcagypptedsgha` (family-wallet).

## Decisioni tecniche

- Gli importi automatici vengono inseriti una sola volta in `movements`, così le viste contabili esistenti li includono subito. `automatic_movements` registra snapshot originale e ciclo di vita. Alla conferma si aggiorna la stessa riga; allo scarto si elimina la sola riga contabile e si conserva il record di acquisizione nello stato discarded. Il dato originale è in sola lettura per i client. I movimenti manuali non hanno una riga di metadati e non devono essere validati.
- Per poter contabilizzare anche le attribuzioni incerte il dispositivo seleziona un portafoglio familiare provvisorio, senza configurare carte. L'acquisizione è limitata all'EUR e allo stesso nucleo. Il portafoglio/categoria possono essere corretti nella maschera di inserimento esistente; lo storico dell'utente suggerisce le assegnazioni successive. Categoria sconosciuta: `Altro` se attiva, altrimenti non attribuita, con conferma rapida bloccata. Non esiste un modello di sottocategorie nella baseline; non si introducono categorie parallele. Note aggiunte come campo facoltativo su tutti i movimenti.
- Credenziali casuali a 256 bit con hash SHA-256, scadenza, revoca, massimo dieci dispositivi attivi per utente per famiglia; endpoint Edge con verifica del token in transazione; nessun identificativo arbitrario per l'utente. I token non compaiono nelle risposte di acquisizione né nello storico. Rate limit 60 richieste/minuto per dispositivo valido; nessuna affermazione di rate limit globale o anti-DDoS. L'endpoint espone solo l'RPC al service role; i client autenticati possono gestire esclusivamente le proprie credenziali. Il role `authenticated` usa una funzione di validazione con controllo della membership, stato e portafoglio.
- Un ID persistente identifica un evento per utente e fonte, anche tra dispositivi; due pagamenti uguali con ID diversi sono indipendenti. Lock di transazione e vincolo di unicità proteggono la concorrenza. Un ID identico con payload differente viene rifiutato. Un invio con l'ID di un'altra famiglia non può leggere o modificare la famiglia originaria.
- Acquisizione/refresh della UI al rientro e a intervalli di 30 secondi, senza ricaricamento completo; non richiede una nuova subscription Realtime. Il polling è sospeso mentre si modifica la spesa. Non equivale a sincronizzazione istantanea.

## Rilascio

1. Verificare che il progetto Supabase e servizio front-end esistenti corrispondano alla baseline. Verificare eventuali avanzamenti della branch main. Non avviare nuovi servizi.
2. Eseguire `npm ci` e `npm run build`; i test locali includono una fixture isolata PGlite. I test su PGlite non sostituiscono un ambiente Supabase di staging: non dimostrano l'effettiva configurazione PostgREST/gateway, i lock su connessioni concorrenti né il trigger Apple Pay fisico.
3. Applicare la migrazione additiva nel progetto autorizzato; verificare grant/RLS e gli advisor. Pubblicare l'Edge Function `automatic-movements` con `verify_jwt=false` (autenticazione personale obbligatoria nell'handler). Verificare che richieste prive di token siano respinte. Non usare chiavi amministrative nei Comandi Rapidi.
4. Pubblicare il front-end soltanto dopo le verifiche di database e funzione. Evitare CircleCI e avvii non necessari di GitHub Actions; eventuali commit di pubblicazione devono rispettare il mandato del PO.
5. Verificare in produzione la raggiungibilità della PWA, gli accessi, l'endpoint senza credenziali e il rendering della configurazione. Il collaudo con pagamenti in produzione richiede il PO.

## Limitazioni e follow-up

- iOS: procedura di coda e reinvio da validare fisicamente; nessuna promessa di funzionamento offline/bloccato o gestione degli arresti HTTP. La guida è in [APPLE_PAY_SHORTCUT.md](APPLE_PAY_SHORTCUT.md).
- Non c'è un canale di acquisizione certificato per altre fonti: il modello dati supporta future sorgenti, ma solo Apple Pay è esposto dall'API.
- Il promemoria push specifico per movimenti pending non è incluso nel candidato; attualmente disponibilità attraverso Home/Da validare. Non sono presenti sottocategorie nella baseline.
- I dati di audit degli invii autenticati riportano esito e data; gli errori non autenticati non vengono attribuiti a un dispositivo. Protezione globale dagli abusi e politiche di conservazione richiedono ulteriori verifiche prima della disponibilità generale.
