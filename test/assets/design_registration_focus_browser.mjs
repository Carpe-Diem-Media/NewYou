// Read-only registration focus regression. Never submit the form or hide DEV tools.
import assert from 'node:assert/strict'
import {createRequire} from 'node:module'
import {resolve} from 'node:path'

const require=createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || '.', 'package.json'))
const base=process.env.DESIGN_SYSTEM_URL || 'http://127.0.0.1:4237'
const selectors=locale=>[
  `.ds-registration-header a[href="/login?locale=${locale}"]`,
  '.ds-registration-header a[lang="af"]',
  '.ds-registration-header a[lang="en"]',
  '#registration-first-name', '#registration-surname', '#registration-email',
  '#registration-password', '#registration-age', '#registration-terms',
  '#registration-form a[href="/legal/terms"]',
  '#registration-form a[href="/legal/privacy"]',
  '#registration-privacy', '#registration-submit'
]
const nativeAutofill=process.env.WELL144_NATIVE_AUTOFILL_TEST==='1'
if(nativeAutofill) {
  const origin=new URL(base)
  assert.equal(process.env.MIX_ENV,'test')
  assert.equal(origin.protocol,'http:')
  assert.equal(origin.hostname,'127.0.0.1')
  assert.ok(Number(origin.port)>=1024 && !origin.username && !origin.password &&
    !origin.search && !origin.hash && origin.pathname==='/')
  assert.match(process.env.NEWYOU_DISPOSABLE_TEST_ID || '',/^[a-f0-9]{32}$/)
}
let browser,checks=0
const posts=[],errors=[],observations=[]
const check=(ok,message)=>{assert.ok(ok,message);checks++}

const fieldIds=['registration-first-name','registration-surname','registration-email','registration-password']
const allowReadOnly=async page=>{
  page.on('pageerror',error=>errors.push(error.message))
  await page.setRequestInterception(true)
  page.on('request',request=>{
    if(request.method()==='POST'){posts.push(new URL(request.url()).pathname);request.abort()}
    else request.continue()
  })
}
const waitLabel=async(page,id,raised)=>{
  const handle=await page.waitForFunction((id,raised)=>{
    const label=document.getElementById(id)?.closest('label')
    const caption=label?.querySelector('.ds-floating-label')
    const input=document.getElementById(id)
    if(!caption || !input)return false
    const matrix=new DOMMatrixReadOnly(getComputedStyle(caption).transform)
    return raised ? Math.abs(matrix.m42)<0.5 && matrix.a>0 && matrix.a<0.995 &&
      caption.getBoundingClientRect().bottom<=input.getBoundingClientRect().top+1
      : matrix.m42>0.5 && Math.abs(matrix.a-1)<0.005
  },{timeout:2200},id,raised)
  await handle.dispose()
}
const reflows=page=>page.evaluate(()=>
  document.documentElement.scrollWidth<=innerWidth+1 &&
  [...document.querySelectorAll('#registration-form label,#registration-form .ds-design-field')]
    .every(n=>n.scrollWidth<=n.clientWidth+1))
let nativeAutofillCases=0
// Native focus belongs to the control; a floating label paints its outline.
// Shadow controls retain their own paint owner rather than the shadow host.
const focused=()=>{
  const host=document.activeElement
  let node=host,depth=0
  while(node?.shadowRoot?.activeElement){node=node.shadowRoot.activeElement;depth++}
  const paint=node.closest('.ds-floating-control') || node
  const style=getComputedStyle(paint),box=paint.getBoundingClientRect()
  const canvas=document.createElement('canvas');canvas.width=canvas.height=1
  const painter=canvas.getContext('2d');painter.fillStyle=style.outlineColor;painter.fillRect(0,0,1,1)
  return {hostId:host.id,tag:node.tagName.toLowerCase(),id:node.id,shadowDepth:depth,
    outlineStyle:style.outlineStyle,outlineWidth:parseFloat(style.outlineWidth),
    outlineColor:style.outlineColor,outlineAlpha:painter.getImageData(0,0,1,1).data[3]/255,
    focusVisible:node.matches(':focus-visible'),paintOwner:paint===node?'native':'floating-label',
    width:box.width,height:box.height}
}
const productRing=state=>state.focusVisible && state.width>0 && state.height>0 &&
  state.outlineStyle!=='none' && state.outlineStyle!=='hidden' && state.outlineWidth>=2 && state.outlineAlpha>=0.5

try {
  browser=await require('puppeteer-core').launch({headless:true,
    executablePath:process.env.CHROME_PATH || '/usr/bin/google-chrome'})
  const page=await browser.newPage()
  await allowReadOnly(page)
  for(const route of ['/','/register'])for(const locale of ['en','af'])for(const width of [320,744,1440]) {
    await page.setViewport({width,height:1000})
    await page.goto(`${base}${route}?locale=${locale}`,{waitUntil:'networkidle0'})
    await page.evaluate(()=>document.fonts.ready)
    const order=selectors(locale),steps=[]
    // Keep the explicit order and the full product tab-stop inventory in sync.
    // This catches newly added controls as well as missing existing controls.
    check(await page.evaluate(order=>{
      const expected=order.map(s=>document.querySelector(s))
      const actual=[...document.querySelectorAll('#main a[href],#main button,#main input,#main select,#main textarea,#main [tabindex]')]
        .filter(n=>n.tabIndex>=0 && !n.matches(':disabled') && n.getClientRects().length)
      return expected.every(Boolean) && new Set(expected).size===expected.length &&
        actual.length===expected.length && actual.every((n,i)=>n===expected[i])
    },order),`${locale}/${width} complete product focus inventory`)
    for(const selector of order) {
      await page.keyboard.press('Tab')
      check(await page.$eval(selector,n=>n===document.activeElement),`${locale}/${width} forward order ${selector}`)
      const state=await page.evaluate(focused)
      check(productRing(state),`${locale}/${width} visible forward focus ${selector}`)
      steps.push({selector,...state})
    }
    for(const selector of order.slice(0,-1).reverse()) {
      await page.keyboard.down('Shift');await page.keyboard.press('Tab');await page.keyboard.up('Shift')
      check(await page.$eval(selector,n=>n===document.activeElement),`${locale}/${width} reverse order ${selector}`)
      check(productRing(await page.evaluate(focused)),`${locale}/${width} visible reverse focus ${selector}`)
    }
    // Negative controls prove this runner rejects a missing focus indicator on
    // each product control family. Restore styles before any further assertion.
    for(const selector of [order[0],'#registration-email','#registration-age','#registration-submit']) {
      await page.focus(selector)
      for(const [property,value] of [['outline-style','none'],['outline-color','transparent']]) {
        check(productRing(await page.evaluate(focused)),`visible baseline before ${property} mutation for ${selector}`)
        const before=await page.$eval(selector,(n,{property,value})=>{n=n.closest('.ds-floating-control') || n;const s=n.getAttribute('style');n.style.setProperty(property,value,'important');return s},{property,value})
        try {check(!productRing(await page.evaluate(focused)),`${property} defect is rejected for ${selector}`)}
        finally {await page.$eval(selector,(n,s)=>{n=n.closest('.ds-floating-control') || n;s===null?n.removeAttribute('style'):n.setAttribute('style',s)},before)}
        check(productRing(await page.evaluate(focused)),`restored ring passes for ${selector}`)
      }
    }
    // Follow actual native Tab stops beyond the product. Report the toolbar and
    // document boundary separately; neither is silently treated as app evidence.
    await page.focus('#registration-submit')
    const boundary=[]
    let exited=false
    for(let i=0;i<12;i++) {
      await page.keyboard.press('Tab')
      const state=await page.evaluate(focused);boundary.push(state)
      const returned=await page.$eval(order[0],n=>n===document.activeElement)
      if(state.tag==='body' || state.tag==='html' || returned){exited=true;break}
    }
    check(exited,`${locale}/${width} no focus trap after submit: ${JSON.stringify(boundary)}`)
    observations.push({route,locale,width,productStops:steps.length,boundary})

    // Real registration consumer states; remain wholly separate from the
    // generic design guide proof and the invalid-only POST witness.
    check(await page.$$eval('#registration-form label.ds-floating-control',nodes=>nodes.length===4),
      `${route}/${locale}/${width} exactly four floating labels`)
    check(await reflows(page),`${route}/${locale}/${width} form without horizontal overflow`)
    for(const id of fieldIds) {
      check(await page.$eval(`#${id}`,n=>n.value==='' &&
        (n.type!=='password' || !n.hasAttribute('value'))),
        `${route}/${locale}/${width} starts empty without a rendered password: ${id}`)
      await waitLabel(page,id,false);checks++
      await page.focus(`#${id}`)
      await waitLabel(page,id,true);checks++
      await page.$eval(`#${id}`,n=>{n.value='Synthetic individual';n.blur()})
      await waitLabel(page,id,true);checks++
      await page.$eval(`#${id}`,n=>{n.value='';n.blur()})
      await waitLabel(page,id,false);checks++
    }

    if(width===320) {
      const id='registration-first-name'
      const saved=await page.$eval(`#${id}`,(n,locale)=>{
        const label=n.closest('label').querySelector('.ds-floating-label')
        const prior={text:label.textContent,style:document.documentElement.getAttribute('style')}
        const longText=locale==='af' ? ' Lang Afrikaanse veldbeskrywing' : ' Long English field description'
        label.textContent+=longText.repeat(5)
        const root=document.documentElement
        root.style.fontSize=`${parseFloat(getComputedStyle(root).fontSize)*2}px`
        return prior
      },locale)
      try {
        await page.focus(`#${id}`)
        await waitLabel(page,id,true);checks++
        check(await reflows(page),`${route}/${locale} long label and doubled text reflow at 320px`)
      } finally {
        await page.$eval(`#${id}`,(n,prior)=>{
          n.closest('label').querySelector('.ds-floating-label').textContent=prior.text
          const root=document.documentElement
          prior.style===null ? root.removeAttribute('style') : root.setAttribute('style',prior.style)
          n.blur()
        },saved)
      }
      await page.emulateMediaFeatures([{name:'prefers-reduced-motion',value:'reduce'}])
      try {
        check(await page.$eval(`#${id}`,n=>{
          const caption=n.closest('label').querySelector('.ds-floating-label')
          return getComputedStyle(caption).transitionDuration==='0s'
        }),`${route}/${locale} product label respects reduced motion`)
      } finally {await page.emulateMediaFeatures([])}
    }
  }
  // Run native autofill only in the explicit synthetic TEST browser lane;
  // ordinary read-only focus proof does not certify it.
  if(nativeAutofill) {
    for(const route of ['/','/register'])for(const locale of ['en','af']) {
      await page.goto(`${base}${route}?locale=${locale}`,{waitUntil:'networkidle0'})
      const cdp=await page.createCDPSession()
      try {
        await cdp.send('DOM.enable');await cdp.send('Autofill.enable')
        const {root}=await cdp.send('DOM.getDocument')
        const {nodeId}=await cdp.send('DOM.querySelector',{nodeId:root.nodeId,selector:'#registration-first-name'})
        const {node}=await cdp.send('DOM.describeNode',{nodeId})
        await cdp.send('Autofill.trigger',{fieldId:node.backendNodeId,address:{fields:[
          {name:'NAME_FIRST',value:'Synthetic'}, {name:'NAME_LAST',value:'Fixture'},
          {name:'EMAIL_ADDRESS',value:'registration-proof@example.test'}
        ]}})
        const populated=await page.waitForFunction(()=>document.getElementById('registration-first-name').matches(':autofill'))
        await populated.dispose()
        await page.$eval('#registration-first-name',n=>n.blur())
        await waitLabel(page,'registration-first-name',true)
        checks++;nativeAutofillCases++
      } finally {await cdp.detach()}
    }
  }
  // Exercise the product with document scripts disabled, without sharing the
  // generic guide's runner or leaving the isolated browser.
  const noScript=await browser.newPage()
  try {
    await allowReadOnly(noScript)
    await noScript.setJavaScriptEnabled(false)
    await noScript.setViewport({width:320,height:1000})
    for(const route of ['/','/register'])for(const locale of ['en','af']) {
      await noScript.goto(`${base}${route}?locale=${locale}`,{waitUntil:'networkidle0'})
      await noScript.type('#registration-first-name','Synthetic')
      await noScript.keyboard.press('Tab')
      const transition=await noScript.$eval('#registration-first-name',n=>
        parseFloat(getComputedStyle(n.closest('label').querySelector('.ds-floating-label')).transitionDuration)*1000)
      assert.ok(Number.isFinite(transition) && transition>=0 && transition<=1000)
      // The site's own animation-frame pollers are disabled along with scripts.
      await new Promise(resolve=>setTimeout(resolve,transition+50))
      check(await noScript.$eval('#registration-first-name',n=>{
        const caption=n.closest('label').querySelector('.ds-floating-label')
        const state=new DOMMatrixReadOnly(getComputedStyle(caption).transform)
        return n.value==='Synthetic' && document.activeElement!==n &&
          Math.abs(state.m42)<0.5 && state.a>0 && state.a<0.995 &&
          caption.getBoundingClientRect().bottom<=n.getBoundingClientRect().top+1
      }),`${route}/${locale} native typing survives blur with document scripts disabled`)
    }
  } finally {await noScript.close()}
  assert.deepEqual(posts,[]);checks++
  assert.deepEqual(errors,[]);checks++
  console.log(JSON.stringify({status:'PASS',checks,browser:await browser.version(),posts:posts.length,nativeAutofillCases,observations,
    exclusions:['Hallmark gate closure','focus contrast measurement','Firefox','WebKit','screen reader','submission states']}))
} finally {if(browser)await browser.close()}
