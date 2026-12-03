"""Browser regression against the published Echo Flutter bundle using a disposable account."""
import json, re, secrets, uuid, os, subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright
SITE='https://echo-app-guide.lunarguide1.chatgpt.site'
with sync_playwright() as pw:
    browser=pw.chromium.launch(channel='chrome',headless=True,args=['--no-sandbox'])
    ctx=browser.new_context(viewport={'width':1100,'height':950})
    page=ctx.new_page()
    candidate=os.environ.get('ECHO_CANDIDATE')
    if candidate:
        for f in ('flutter_bootstrap.js','main.dart.js'):
            page.route('**/app/'+f,lambda route: route.fulfill(path=str(Path(candidate)/route.request.url.rsplit('/',1)[-1]),content_type='application/javascript'))
    page.set_default_timeout(25000)
    email='echo-webcheck-'+uuid.uuid4().hex+'@example.com'
    password='Qa9.'+secrets.token_hex(15)
    state={}
    def response(resp):
        path=resp.url.split('?')[0]
        if '/api/v1/auth/' in path and resp.request.method=='POST':
            print(resp.request.method,path.rsplit('/api/v1/',1)[1],resp.status,flush=True)
            if resp.ok and ('/login/' in path or '/register/' in path):
                body=resp.json(); state.update(token=body['access'],uid=body['user']['id'],last_action=path)
    page.on('response',response)
    def button(name):
        return page.locator('flt-semantics[role=button]').filter(has_text=re.compile('^'+re.escape(name)+'$')).or_(page.get_by_role('button',name=name,exact=True)).first
    def credentials():
        eye=button('Show password')
        eye.wait_for(state='visible')
        page.wait_for_timeout(500)
        box=eye.bounding_box()
        x=box['x']-120
        y=box['y']+box['height']/2
        page.mouse.click(x,y-64);page.keyboard.insert_text(email)
        page.mouse.click(x,y);page.keyboard.insert_text(password)
    try:
        page.goto(SITE+'/app/',wait_until='domcontentloaded',timeout=120000)
        page.locator('flt-semantics-placeholder').evaluate('(e)=>e.click()',timeout=90000)
        print('Onboarding',flush=True)
        button('Skip').click()
        print('Selecting registration',flush=True)
        button('Create an account').click()
        print('Entering details',flush=True)
        credentials()
        button('Create account').click()
        button('Skip for now').click(timeout=120000)
        headers={'Authorization':'Bearer '+state['token']}
        body='Echo writing stays visible'
        r=ctx.request.post(SITE+'/api/v1/social/posts/',headers=headers,data={'body':body,'audience':'private','publish_key':str(uuid.uuid4())}, timeout=45000)
        print('Private test Echo',r.status,flush=True)
        assert r.status==201
        state['post']=r.json()['id']
        page.get_by_text(re.compile(r'^Community\s+Tab 2 of 5$')).last.click(timeout=45000)
        print('Opened Community; showing own and followed Echoes',flush=True)
        page.get_by_text(re.compile(r'^Following
        button('Echo options').first.click()
        page.get_by_text('Preview Echo Card',exact=True).last.click()
        print('Opened Echo Card',flush=True)
        button('Download card').wait_for(timeout=35000)
        page.screenshot(path='card-preview.png')
        with page.expect_download(timeout=45000) as started:
            button('Download card').click()
        path='written-card.png'
        started.value.save_as(path)
        words=subprocess.check_output(['tesseract',path,'stdout'],stderr=subprocess.DEVNULL,text=True)
        print('Original sentence readable in downloaded PNG:',body.lower() in words.lower(),flush=True)
        from PIL import Image
        preview_words=subprocess.check_output(['tesseract','card-preview.png','stdout'],stderr=subprocess.DEVNULL,text=True)
        readable=body.lower() in words.lower()
        preview_readable=body.lower() in preview_words.lower()
        print('Original sentence readable in the browser preview:',preview_readable,flush=True)
        assert readable and preview_readable
    except Exception as e:
        # Record controls and HTTP outcomes only. Never record field values or tokens.
        print(type(e).__name__,str(e).split('Call log:')[0][:380],flush=True)
        print('Visible card controls:',page.locator('flt-semantics').evaluate_all("""els=>els.map(e=>(e.innerText||e.getAttribute('aria-label')||'').trim()).filter(x=>x.length<65&&/Following|Echo writing stays|Echo options|Echo Card|Download card|Retry|Feed|Community/.test(x)).slice(-25)"""),flush=True)
        raise SystemExit(1)
    finally:
        if state.get('token'):
            try:
                if state.get('post'):
                    ctx.request.delete(SITE+'/api/v1/social/posts/'+str(state['post'])+'/',headers={'Authorization':'Bearer '+state['token']})
                result=ctx.request.post(SITE+'/api/v1/auth/account/deactivate/',data={'password':password},
                    headers={'Authorization':'Bearer '+state['token']},timeout=90000)
                print('Disposable account cleanup',result.status,flush=True)
            except Exception: print('Disposable account cleanup could not be confirmed.',flush=True)
        browser.close()

)).last.click()
        print('Waiting for the Echo on the fresh feed',flush=True)
        page.get_by_text(body,exact=False).last.wait_for(timeout=25000)
        print('Found the private written Echo',flush=True)
        button('Echo options').first.click()
        page.get_by_text('Preview Echo Card',exact=True).last.click()
        button('Download card').wait_for(timeout=45000)
        page.screenshot(path='card-preview.png')
        with page.expect_download(timeout=45000) as started:
            button('Download card').click()
        path='written-card.png'
        started.value.save_as(path)
        words=subprocess.check_output(['tesseract',path,'stdout'],stderr=subprocess.DEVNULL,text=True)
        print('Original sentence readable in downloaded PNG:',body.lower() in words.lower(),flush=True)
        from PIL import Image
        preview_words=subprocess.check_output(['tesseract','card-preview.png','stdout'],stderr=subprocess.DEVNULL,text=True)
        readable=body.lower() in words.lower()
        preview_readable=body.lower() in preview_words.lower()
        print('Original sentence readable in the browser preview:',preview_readable,flush=True)
        assert readable and preview_readable
    except Exception as e:
        # Record controls and HTTP outcomes only. Never record field values or tokens.
        print(type(e).__name__,str(e).split('Call log:')[0][:380],flush=True)
        raise SystemExit(1)
    finally:
        if state.get('token'):
            try:
                if state.get('post'):
                    ctx.request.delete(SITE+'/api/v1/social/posts/'+str(state['post'])+'/',headers={'Authorization':'Bearer '+state['token']})
                result=ctx.request.post(SITE+'/api/v1/auth/account/deactivate/',data={'password':password},
                    headers={'Authorization':'Bearer '+state['token']},timeout=90000)
                print('Disposable account cleanup',result.status,flush=True)
            except Exception: print('Disposable account cleanup could not be confirmed.',flush=True)
        browser.close()

