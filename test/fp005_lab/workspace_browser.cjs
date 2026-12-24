// Disposable loopback browser journey. Never persist pages, form values or traces.
const {chromium} = require("playwright");
const assert = require("node:assert/strict");
const [participant, editor, commerce, reviewer, publisher] = process.argv.slice(2);
let step = "launch";
(async () => {
  const browser = await chromium.launch({headless:true});
  try {
    const page = await browser.newPage({viewport:{width:390,height:844}});
    const staff = await browser.newPage();
    async function act(tab, action) {
      step = action;
      const form = tab.locator('form[data-action="'+action+'"]');
      const [res] = await Promise.all([tab.waitForNavigation(),form.locator('button').click()]);
      if(res.status()!==200) console.log("status=",res.status());
      assert.equal(res.status(),200);
    }
    if(process.env.FP005_CASE==="browser_refund"){
      await page.goto(participant);
      await page.selectOption('#choice','b');
      await act(page,'intake');
      await act(page,'refund');
      await staff.goto(commerce);
      await act(staff,'settle');
      await page.reload();
      assert.equal(await page.locator('.status').textContent(),'Refunded');
      console.log("PASS: wellness, refund request, separate commercial correction and closure");
      return;
    }
    step="editor";
    await staff.goto(editor);
    assert.equal(await staff.locator('[data-action=approve_en]').count(),0);
    assert.equal(await staff.locator('[data-action=publish]').count(),0);
    await staff.fill('#en','Sample week');
    await staff.fill('#af','Voorbeeldweek');
    async function publish(){
      await act(staff,'save');
      await staff.goto(reviewer);
      await act(staff,'approve_en');
      await act(staff,'approve_af');
      await staff.goto(publisher);
      await act(staff,'publish');
    }
    await publish();
    step="participant";
    await page.goto(participant);
    const stale = await browser.newPage();
    await stale.goto(participant);
    await act(page,'intake');
    const [rejected] = await Promise.all([stale.waitForNavigation(),stale.locator('[data-action=intake] button').click()]);
    assert.equal(rejected.status(),409);
    assert.equal(rejected.headers()['cache-control'],'no-store');
    assert.equal(await stale.locator('[role=status]').count(),1);
    await stale.close();
    await act(page,'generate');
    assert.equal(await page.locator('.day').count(),7);
    assert.equal(await page.locator('.day li').count(),21);
    assert.equal(await page.locator('#plan-heading').textContent(),'Sample week');
    await page.locator('.day summary').first().click();
    assert.match(await page.locator('.day details[open] p').textContent(),/apple/);
    assert.notEqual(await page.locator('.day summary').first().textContent(),await page.locator('.day summary').nth(3).textContent());
    assert(await page.evaluate(()=>document.documentElement.scrollWidth <= innerWidth));
    for (const action of ['activate','progress','pause','resume','switch_locale','switch_unit']) await act(page,action);
    await page.reload();
    assert.equal(await page.locator('html').getAttribute('lang'),'af');
    assert.equal(await page.locator('#plan-heading').textContent(),'Voorbeeldweek');
    assert.match(await page.locator('.day').first().textContent(),/kcal/);
    await page.locator('.day summary').first().click();
    assert.match(await page.locator('.day details[open] p').textContent(),/appel/);
    await act(page,'reassess');
    await act(page,'regenerate');
    assert.equal(await page.locator('details li').count(),7);
    assert.equal(await page.locator('form[data-action="regenerate"]').count(),0);
    await act(page,'safety_update');
    assert.equal(await page.locator('.day').count(),0);
    await act(page,'correct_observation');
    await act(page,'recheck');
    await act(page,'resume');
    await staff.goto(editor);
    await staff.fill('#en','New edition');
    await staff.fill('#af','Nuwe weergawe');
    await publish();
    await page.reload();
    assert.equal(await page.locator('.day').count(),7);
    assert.equal(await page.locator('#plan-heading').textContent(),'Voorbeeldweek');
    await staff.reload();
    await act(staff,'withdraw');
    await page.reload();
    assert.equal(await page.locator('.day').count(),7);
    assert.equal(await page.locator('#plan-heading').textContent(),'Voorbeeldweek');
    await act(page,'pause');
    await act(page,'resume');
    await act(page,'switch_locale');
    assert.equal(await page.locator('#plan-heading').textContent(),'Sample week');
    console.log("PASS: purchased edition stays usable after unrelated successor withdrawal");
  } finally {await browser.close();}
})().catch(error=>{console.error("Browser failure at",step,error.name);process.exitCode=1;});
