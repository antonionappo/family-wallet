import {useEffect,useState} from 'react';
import type {SupabaseClient} from '@supabase/supabase-js';

type WalletChoice={id:string;name:string;family_id:string|null;visibility:string;archived:boolean};
type Device={id:string;label:string;wallet_id:string;expires_at:string;revoked_at:string|null;last_sent_at:string|null};
type Event={id:number;device_id:string;sent_at:string;code:string};
const endpoint=import.meta.env.VITE_SUPABASE_URL+'/functions/v1/automatic-movements';
const formatDate=(s:string)=>new Date(s).toLocaleString('it-IT');
export function Integrations({db,wallets}:{db:SupabaseClient;wallets:WalletChoice[]}){
 const [devices,setDevices]=useState<Device[]>([]),[events,setEvents]=useState<Event[]>([]),[label,setLabel]=useState('iPhone'),[wallet,setWallet]=useState(''),[token,setToken]=useState(''),[busy,setBusy]=useState(false),[error,setError]=useState(''),[notice,setNotice]=useState('');
 const choices=wallets.filter(w=>!w.archived&&w.visibility==='family');
 const selected=choices.some(w=>w.id===wallet)?wallet:choices[0]?.id||'';
 async function load(){const [d,e]=await Promise.all([db.from('integration_devices').select('id,label,wallet_id,expires_at,revoked_at,last_sent_at').order('created_at',{ascending:false}),db.from('integration_events').select('id,device_id,sent_at,code').order('sent_at',{ascending:false}).limit(100)]);if(d.error||e.error)setError(d.error?.message||e.error?.message||'Errore');else{setDevices(d.data||[]);setEvents(e.data||[])}}
 useEffect(()=>{void load();const interval=window.setInterval(()=>void load(),15000);return()=>window.clearInterval(interval)},[]);
 async function generate(){if(!selected||!label.trim()||busy)return;setBusy(true);setError('');setToken('');try{const {data,error:e}=await db.rpc('create_integration_device',{wid:selected,device_label:label});if(e)throw e;setToken(data.token);await load()}catch(e){setError((e as Error).message)}finally{setBusy(false)}}
 async function revoke(id:string){setBusy(true);setError('');try{const {error:e}=await db.rpc('revoke_integration_device',{did:id});if(e)throw e;setToken('');await load()}catch(e){setError((e as Error).message)}finally{setBusy(false)}}
 async function copy(value:string){try{await navigator.clipboard.writeText(value);setNotice('Copiato.')}catch{setNotice('Copia non disponibile: seleziona il testo manualmente.')}}
 return <section className="card"><h3>Apple Pay</h3><p>Registra automaticamente le spese nel portafoglio familiare provvisorio. Non servono configurazioni delle carte.</p>
 {error&&<p role="alert">{error}</p>}{notice&&<p role="status">{notice}</p>}
 <form onSubmit={e=>{e.preventDefault();void generate()}}><label>Nome dispositivo<input required maxLength={80} value={label} onChange={e=>setLabel(e.target.value)}/></label><label>Portafoglio provvisorio<select required value={selected} onChange={e=>setWallet(e.target.value)}>{choices.map(w=><option key={w.id} value={w.id}>{w.name}</option>)}</select></label><button className="primary" disabled={busy||!selected}>Attiva dispositivo e genera token</button></form>
 {!choices.length&&<p>Crea prima un portafoglio condiviso.</p>}
 {token&&<div className="card"><strong>Token personale (mostrato una sola volta)</strong><p>Non condividere il comando con il token inserito.</p><input readOnly value={token} aria-label="Token personale" onFocus={e=>e.target.select()}/><button type="button" onClick={()=>void copy(token)}>Copia token</button> <button type="button" onClick={()=>setToken('')}>Nascondi</button></div>}
 <h4>Dispositivi</h4>{!devices.length&&<small>Nessun dispositivo configurato.</small>}{devices.map(d=><div key={d.id} className="integration-device"><strong>{d.label}</strong><small> · {d.revoked_at?'Revocato':Date.parse(d.expires_at)<=Date.now()?'Scaduto':'Attivo'}</small><p>Ultimo invio: {d.last_sent_at?formatDate(d.last_sent_at):'nessuno'} · Scadenza: {formatDate(d.expires_at)}</p>{!d.revoked_at&&<button disabled={busy} onClick={()=>void revoke(d.id)}>Disattiva / revoca</button>}</div>)}
 <h4>Comando rapido</h4><label>URL API<input readOnly value={endpoint} onFocus={e=>e.target.select()}/></label><button type="button" onClick={()=>void copy(endpoint)}>Copia URL</button><p><a href="https://www.icloud.com/shortcuts/4c6373b53995451593f71ece2fc71775" target="_blank" rel="noreferrer">Comando originale (senza integrazione)</a></p><details><summary>Configurazione</summary><p>Apri il comando esistente in Comandi Rapidi. Dopo la registrazione nelle Note, prepara un dizionario JSON con source=apple_pay, external_id (identificativo univoco persistente), amount (numero), currency=EUR, merchant, card (facoltativo), acquired_at (ISO 8601). Salva il dizionario in File prima della richiesta POST. Usa l'indirizzo API e l'intestazione Authorization: Bearer seguita dal tuo token. Cancella il file solo dopo una risposta con ok=true. Per reinviare, usa lo stesso file e identificativo.</p><p>Per un nuovo token revoca il vecchio dispositivo e genera uno nuovo. Il token è personale: ogni familiare deve generarne uno dal proprio accesso.</p></details>
 <h4>Ultimi invii</h4>{!events.length&&<small>Nessun invio registrato.</small>}{events.map(e=><div className="row" key={e.id}><span>{devices.find(d=>d.id===e.device_id)?.label||'Dispositivo'} · {formatDate(e.sent_at)}</span><strong>{e.code}</strong></div>)}
 </section>
}
