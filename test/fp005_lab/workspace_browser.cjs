// Disposable loopback browser journey. Never persist pages, form values or traces.
const {chromium} = require("playwright");
const assert = require("node:assert/strict");
const [participant, editor, commerce, reviewer, publisher, safety, nutrition] = process.argv.slice(2);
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
    if(process.env.FP005_CASE==="browser_food"){
      step="nutrition listener";
      assert(nutrition);
      await staff.setViewportSize({width:390,height:844});
      await staff.goto(nutrition);
      assert.equal(await staff.locator('[data-food]').count(),12);
      async function search(scope, query) {
        await staff.selectOption('#scope',scope);
        await staff.fill('#query',query);
        await act(staff,'search');
        assert(await staff.evaluate(()=>document.documentElement.scrollWidth <= innerWidth));
        return staff.locator('#results').textContent();
      }
      assert.match(await search('usda','167512'),/Pillsbury/);
      assert.match(await search('za','Granola'),/Open Food Facts row/);
      assert.match(await search('barcode','0075070350560'),/Granola French Vanilla/);
      assert.match(await search('barcode','6009207860350'),/apple/);
      assert.equal(await staff.inputValue('[name=target]'),'');
      await staff.selectOption('[name=target]',{label:'apple'});
      await act(staff,'match');
      assert.match(await staff.locator('#results').textContent(),/Linked to apple/);
      await page.goto(participant);
      await act(page,'intake');
      const old = await browser.newPage();
      await old.goto(nutrition);
      await act(staff,'withdraw-oats');
      const [staleFood] = await Promise.all([old.waitForNavigation(),old.locator('[data-action=withdraw-oats] button').click()]);
      assert.equal(staleFood.status(),409);
      await old.close();
      assert.match(await staff.locator('[data-food=oats]').textContent(),/Withdrawn/);
      await act(page,'generate');
      step = "invalidated food request";
      assert.match(await page.locator('.status').textContent(),/We couldn’t complete your plan\. Your purchase is still available\./);
      assert.equal(await page.locator('[data-action=generate]').count(),0);
      assert.equal(await page.locator('.day').count(),0);
      await act(staff,'approve-oats');
      await page.reload();
      assert.equal(await page.locator('[data-action=generate]').count(),0);
      await act(page,'revise');
      await act(page,'intake');
      await act(page,'generate');
      assert.equal(await page.locator('.day').count(),7);
      assert(await page.evaluate(()=>document.documentElement.scrollWidth <= innerWidth));
      console.log("PASS: food search, explicit match, invalidation and seven days from fresh intake");
      return;
    }
    if(process.env.FP005_CASE==="browser_infeasible"){
      await page.goto(participant);
      await page.selectOption('#exclude','both');
      await act(page,'intake');
      await act(page,'generate');
      assert.match(await page.locator('.status').textContent(),/No sample matches/);
      assert.equal(await page.locator('.day, [data-action=generate]').count(),0);
      await act(page,'switch_locale');
      assert.match(await page.locator('.status').textContent(),/Geen voorbeeld pas/);
      await act(page,'revise');
      assert.equal(await page.inputValue('#exclude'),'both');
      await page.selectOption('#exclude','oats');
      await act(page,'intake');
      await act(page,'generate');
      assert.equal(await page.locator('.day').count(),7);
      assert.equal(await page.locator('[data-action=refund]').count(),0);
      console.log("PASS: bilingual infeasible selection, preserved choices and revised delivery");
      return;
    }
    if(process.env.FP005_CASE==="browser_routes"){
      await page.goto(participant);
      await page.selectOption('#choice','d');
      await page.selectOption('#stage','save');
      await page.selectOption('#meals','4');
      await act(page,'intake');
      await page.reload();
      assert.equal(await page.inputValue('#choice'),'d');
      assert.equal(await page.inputValue('#meals'),'4');
      await act(page,'intake');
      assert.equal(await page.locator('.status').textContent(),'More information needed');
      await page.selectOption('#choice','c');
      await act(page,'intake');
      assert.equal(await page.locator('.status').textContent(),'Waiting for review');
      assert.equal(await page.locator('[data-action=generate]').count(),0);
      await staff.goto(safety);
      await act(staff,'return_intake');
      await page.reload();
      await page.selectOption('#choice','a');
      await act(page,'intake');
      await act(page,'generate');
      assert.equal(await page.locator('.day li').count(),28);
      await act(page,'activate');
      await page.selectOption('#rating','concern');
      await act(page,'progress');
      await act(page,'switch_locale');
      assert.equal(await page.locator('.status').textContent(),'Veiligheidshersiening nodig');
      assert.equal(await page.locator('.day').count(),0);
      await act(page,'correct_observation');
      await act(page,'recheck');
      await act(page,'resume');
      assert.equal(await page.locator('.day').count(),7);
      assert(await page.evaluate(()=>document.documentElement.scrollWidth <= innerWidth));
      console.log("PASS: resume, incomplete, professional review, four meals, safety referral and correction");
      return;
    }
    if(process.env.FP005_CASE==="browser_pair"){
      const [second,,secondCommerce] = process.argv.slice(9);
      await page.goto(participant);
      await act(page,'intake');
      await act(page,'generate');
      await staff.goto(second);
      assert.equal(await staff.locator('.day').count(),0);
      await staff.selectOption('#choice','b');
      await act(staff,'intake');
      await act(staff,'refund');
      await staff.goto(secondCommerce);
      await act(staff,'settle');
      await staff.goto(second);
      assert.equal(await staff.locator('.status').textContent(),'Refunded');
      await page.reload();
      assert.equal(await page.locator('.day').count(),7);
      await act(page,'activate');
      console.log("PASS: two participants, independent assessment, delivery and refund");
      return;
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
    async function rejectedForm(selector, field, value, message) {
      const form = page.locator('[data-action="'+selector+'"]');
      await form.locator('[name="'+field+'"]').evaluate((el,value)=>{
        if (el.tagName === 'SELECT') el.add(new Option(value,value));
        el.value=value;
      },value);
      const [response] = await Promise.all([page.waitForNavigation(),form.locator('button').click()]);
      assert.equal(response.status(),422);
      assert.match(await page.locator('[role=status]').textContent(),message);
    }
    step='invalid intake';
    await rejectedForm('intake','exclude','unknown',/not allowed or invalid/);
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
    assert.match(await page.locator('.day').first().textContent(),/3002 kJ/);
    assert.equal(await page.locator('#plan-heading').textContent(),'Sample week');
    await page.locator('.day summary').first().click();
    assert.match(await page.locator('.day details[open] p').textContent(),/apple/);
    assert.notEqual(await page.locator('.day summary').first().textContent(),await page.locator('.day summary').nth(3).textContent());
    assert(await page.evaluate(()=>document.documentElement.scrollWidth <= innerWidth));
    for (const action of ['activate','progress','pause','resume','switch_locale','switch_unit']) await act(page,action);
    await page.reload();
    assert.equal(await page.locator('html').getAttribute('lang'),'af');
    assert.equal(await page.locator('#plan-heading').textContent(),'Voorbeeldweek');
    assert.match(await page.locator('.day').first().textContent(),/717 kcal/);
    await page.locator('.day summary').first().click();
    assert.match(await page.locator('.day details[open] p').textContent(),/appel/);
    await act(page,'reassess');
    await act(page,'regenerate');
    assert.equal(await page.locator('details li').count(),7);
    assert.equal(await page.locator('form[data-action="regenerate"]').count(),0);
    await act(page,'safety_update');
    assert.equal(await page.locator('.day').count(),0);
    await rejectedForm('correct_observation','action','recheck',/Korrigeer/);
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
    await act(staff,'revoke_media');
    await page.reload();
    assert.equal(await page.locator('.day, img').count(),0);
    await act(staff,'restore_media');
    await page.reload();
    assert.equal(await page.locator('.day').count(),7);
    assert.equal(await page.locator('img').evaluate(img=>img.naturalWidth>0),true);
    await act(staff,'withdraw');
    await page.reload();
    assert.equal(await page.locator('.day').count(),0);
    console.log("PASS: bilingual publication, mobile journey, reload and withdrawal");
  } finally {await browser.close();}
})().catch(error=>{console.error("Browser failure at",step,error.name);process.exitCode=1;});
