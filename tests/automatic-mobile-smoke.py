import json,time,base64,datetime,mimetypes,os
from pathlib import Path
from playwright.sync_api import sync_playwright
A='00000000-0000-4000-8000-000000000001';B='00000000-0000-4000-8000-000000000002';F='10000000-0000-4000-8000-000000000001';W='20000000-0000-4000-8000-000000000001';M='30000000-0000-4000-8000-000000000001';P='40000000-0000-4000-8000-000000000001';ID='50000000-0000-4000-8000-000000000001'
def b64(x):return base64.urlsafe_b64encode(json.dumps(x).encode()).decode().rstrip('=')
now=int(time.time()); date=datetime.date.today().isoformat();month=date[:7]
user={'id':A,'aud':'authenticated','role':'authenticated','email':'synthetic@example.invalid','app_metadata':{},'user_metadata':{},'created_at':date+'T00:00:00Z'}
token=b64({'alg':'HS256','typ':'JWT'})+'.'+b64({'aud':'authenticated','sub':A,'exp':now+3600,'iat':now,'role':'authenticated'})+'.fake'
session={'access_token':token,'refresh_token':'synthetic-refresh','expires_in':3600,'expires_at':now+3600,'token_type':'bearer','user':user}
mov={'id':M,'wallet_id':W,'created_by':B,'description':'Synthetic groceries','amount':45.04,'kind':'expense','category':'Altro','occurred_on':date,'spent_by':B,'family_person_id':P,'transfer_id':None,'recurring_id':None,'paid_on':None,'notes':None}
auto={'id':ID,'family_id':F,'acquired_by':B,'source':'apple_pay','movement_id':M,'status':'pending','needs_category':True,'received_at':date+'T10:00:00Z','original':{'merchant':'Synthetic groceries','amount':45.04,'currency':'EUR','card':'Unknown card','acquired_at':date+'T10:00:00Z'}}
data={'wallets':[{'id':W,'name':'Synthetic wallet','visibility':'family','owner_id':A,'family_id':F,'opening_balance':0,'archived':False}],'families':[{'id':F,'name':'Synthetic family','owner_id':A}],'movements':[mov],'family_members':[{'family_id':F,'user_id':A,'role':'owner'},{'family_id':F,'user_id':B,'role':'member'}],'user_profiles':[{'user_id':A,'display_name':'Synthetic owner'},{'user_id':B,'display_name':'Synthetic member'}],'family_people':[{'id':P,'family_id':F,'display_name':'Synthetic member','user_id':B,'archived':False}],'wallet_categories':[{'id':'100','family_id':F,'user_id':None,'name':'Altro','archived':False},{'id':'101','family_id':F,'user_id':None,'name':'Alimentari','archived':False}],'wallet_monthly_summary':[{'wallet_id':W,'month':month,'income':0,'expense':45.04}],'wallet_movement_totals':[{'wallet_id':W,'net_movements':-45.04,'movement_count':1}],'automatic_movements':[auto]}
rpc=[];errors=[]
with sync_playwright() as pw:
 browser=pw.chromium.launch(executable_path=os.environ.get('CHROMIUM_PATH'),headless=True,args=['--no-sandbox','--disable-dev-shm-usage'])
 ctx=browser.new_context(viewport={'width':390,'height':844},is_mobile=True,has_touch=True,service_workers='block')
 ctx.add_init_script("localStorage.setItem('sb-synthetic-auth-token',"+json.dumps(json.dumps(session))+")")
 page=ctx.new_page();page.on('pageerror',lambda e: errors.append(str(e)))
 def handle(route):
  req=route.request;path=req.url.split('synthetic.supabase.co')[1].split('?')[0];headers={'access-control-allow-origin':'*','access-control-allow-headers':'*','access-control-allow-methods':'GET,POST,PATCH,DELETE,OPTIONS','access-control-expose-headers':'content-range','content-type':'application/json'}
  if req.method=='OPTIONS':return route.fulfill(status=204,headers=headers)
  if path=='/auth/v1/user':out=user
  elif path=='/rest/v1/rpc/review_automatic_movement':
   payload=req.post_data_json;rpc.append(payload);changes=payload['changes'];mov.update({k:v for k,v in changes.items() if k!='created_by'});auto.update(status='confirmed',needs_category=False);out=True
  elif path.startswith('/rest/v1/'):
   table=path.split('/')[-1];out=data.get(table,[])
   if table=='movements' and 'recurring_id=not.is.null' in req.url:out=[]
   headers['content-range']='0-'+str(max(0,len(out)-1))+'/'+str(len(out))
  else:out={}
  route.fulfill(status=200,headers=headers,body=json.dumps(out))

 def local(route):
  path=route.request.url.split('http://127.0.0.1:4179')[1].split('?')[0];path='index.html' if path=='/' else path.lstrip('/');file=Path(__file__).resolve().parents[1] / 'dist' / path;route.fulfill(status=200,content_type=mimetypes.guess_type(file)[0] or 'application/octet-stream',body=open(file,'rb').read())
 page.route('http://127.0.0.1:4179/**',local);page.route('https://synthetic.supabase.co/**',handle);page.goto('http://127.0.0.1:4179/');page.get_by_role('button',name='Controlla movimenti').wait_for(timeout=15000)
 page.get_by_text('1 · 45,04',exact=False).wait_for();page.get_by_role('button',name='Controlla movimenti').click();page.get_by_text('Categoria da verificare',exact=False).wait_for();page.get_by_role('button',name='Modifica',exact=True).click();page.get_by_role('button',name='Salva e conferma').wait_for();assert not page.get_by_role('button',name='Salva e conferma').is_enabled();page.locator('form.entry-panel select').nth(2).select_option('Alimentari');page.locator('form.entry-panel textarea').fill('Synthetic note');page.get_by_role('button',name='Annulla modifica').click();page.get_by_text('Categoria da verificare',exact=False).wait_for();assert not rpc
 page.get_by_role('button',name='Modifica',exact=True).click();page.locator('form.entry-panel select').nth(2).select_option('Alimentari');page.locator('form.entry-panel textarea').fill('Synthetic confirmed note');page.get_by_role('button',name='Salva e conferma').click();page.get_by_text('Movimento confermato.',exact=True).wait_for();assert len(rpc)==1;assert rpc[0]['aid']==ID;assert rpc[0]['changes']['notes']=='Synthetic confirmed note';assert rpc[0]['changes']['spent_by']==B
 assert not errors,errors
 print('Mobile 390×844: dashboard, pending list, existing full form, blocked unknown category, cancel, cross-user attribution and save-and-confirm RPC verified against mock API. No browser JS errors.')
 browser.close()
