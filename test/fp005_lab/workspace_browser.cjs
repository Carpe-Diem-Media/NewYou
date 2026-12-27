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
    if (process.env.FP005_CASE === "browser_repeat_concern") {
      await page.goto(participant);
      await page.selectOption("#choice", "a");
      await act(page, "intake");
      await act(page, "generate");
      await act(page, "activate");

      for (const [locale, period, count, label, receipt, hold, paused, active] of [
        ["en", "daily", 1, "Day", "Safety change reported", "Safety review needed", "Paused", "Active"],
        ["af", "weekly", 2, "Week", "Veiligheidsverandering aangemeld", "Veiligheidshersiening nodig", "Onderbreek", "Aktief"],
      ]) {
        if (locale === "af") await act(page, "switch_locale");
        assert.equal(await page.locator("html").getAttribute("lang"), locale);
        assert.equal(await page.locator(".status").innerText(), active);

        await page.selectOption("#period", period);
        await page.selectOption("#rating", "concern");
        await act(page, "progress");
        await page.reload();
        step = "concern hold " + locale;
        assert.equal(await page.locator(".status").innerText(), hold);
        assert.equal(await page.locator(".day").count(), 0);

        await act(page, "correct_observation");
        await act(page, "recheck");
        await page.reload();
        step = "manual resume still required " + locale;
        assert.equal(await page.locator(".status").innerText(), paused);
        assert.equal(await page.locator('form[data-action="resume"]').count(), 1);

        await act(page, "resume");
        await page.reload();
        step = "concern history " + locale;
        assert.equal(await page.locator(".status").innerText(), active);
        assert.equal(await page.locator(".day").count(), 7);
        const rows = await page.locator('[aria-labelledby="progress-heading"] li').allTextContents();
        assert.equal(rows.length, count);
        const current = rows.map((row) => row.replace(/\s+/gu, " ").trim());
        assert.equal(
          current.filter((row) => row.startsWith(label + " ") && row.endsWith(receipt)).length,
          1,
        );
      }

      console.log("PASS: daily and weekly synthetic concern holds each require corrected manual resume");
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
    if (process.env.FP005_CASE === "browser_four_meals") {
      await page.goto(participant);
      await page.selectOption("#choice", "a");
      await page.selectOption("#meals", "4");
      await act(page, "intake");
      await act(page, "generate");

      // Exact synthetic quantities, asserted against both localized projections.
      const shopping = [
        [640, "diced apple", "appelblokkies"],
        [400, "cooked beans", "gaar bone"],
        [700, "cooked carrots", "gaar wortels"],
        [360, "fully cooked chicken", "deurgaar hoender"],
        [600, "cooked lentils in cooking water", "gaar lensies in kookwater"],
        [720, "prepared oats", "voorbereide hawermout"],
        [540, "sliced pear", "peerskyfies"],
        [800, "baked potato", "gebakte aartappel"],
        [1050, "cooked rice", "gaar rys"],
        [450, "yogurt", "jogurt"],
      ];

      async function verifyWeek(locale, caption, labelColumn) {
        step = "four-meal document language " + locale;
        assert.equal(await page.locator("html").getAttribute("lang"), locale);
        const days = await page.locator(".day").all();
        assert.equal(days.length, 7);
        step = "four meals per day " + locale;
        for (const day of days) assert.equal(await day.locator("li").count(), 4);
        step = "four-meal shopping list " + locale;
        const summary = page.getByText(caption, { exact: true });
        await summary.click();
        assert.equal(
          await summary.locator("xpath=..").locator("p").textContent(),
          shopping.map((row) => row[0] + " g " + row[labelColumn]).join(", "),
        );
      }

      await verifyWeek("en", "Shopping list", 1);
      await act(page, "switch_locale");
      await page.reload();
      await verifyWeek("af", "Inkopielys", 2);
      console.log("PASS: four meals per synthetic day and exact bilingual shopping quantities");
      return;
    }
    if (process.env.FP005_CASE === "browser_stale_copy") {
      await page.goto(participant);
      const stale = await browser.newPage();

      for (const [locale, message, unitLabel] of [
        ["en", "Changes weren’t saved. Check the current version.", "kJ"],
        ["af", "Nie gestoor nie. Gaan die huidige weergawe na.", "kcal"],
      ]) {
        if (locale === "af") await act(page, "switch_locale");
        await stale.goto(participant);
        assert.equal(await stale.locator("html").getAttribute("lang"), locale);
        await act(page, "switch_unit");

        // A normal second tab still holds the previous rendered version.
        step = "stale intake response " + locale;
        await stale.selectOption("#choice", "b");
        const [res] = await Promise.all([
          stale.waitForNavigation(),
          stale.locator('form[data-action="intake"] button').click(),
        ]);
        assert.equal(res.status(), 409);
        assert.equal(await stale.locator("html").getAttribute("lang"), locale);
        step = "exact stale intake copy " + locale;
        assert.equal(await stale.getByRole("status").innerText(), message);
        step = "unchanged intake after stale response " + locale;
        assert.equal(await stale.locator('form[data-action="intake"]').count(), 1);
        assert.equal(
          await stale.locator('form[data-action="switch_unit"] button').innerText(),
          unitLabel,
        );
        await page.reload();
        assert.equal(await page.locator('form[data-action="intake"]').count(), 1);
      }

      console.log("PASS: exact English and Afrikaans stale notice without advancing intake");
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
    assert.equal(await page.locator('.day').count(),7);
    assert.equal(await page.locator('#plan-heading').textContent(),'Voorbeeldweek');
    await act(page,'pause');
    await act(page,'resume');
    await act(page,'switch_locale');
    assert.equal(await page.locator('#plan-heading').textContent(),'Sample week');
    console.log("PASS: purchased edition stays usable after unrelated successor withdrawal");
    await staff.reload();
    await act(staff,'revoke_media');
    await page.reload();
    assert.equal(await page.locator('.day, img').count(),0);
    console.log("PASS: bilingual publication, retained purchase after withdrawal and loss of shared media rights");
  } finally {await browser.close();}
})().catch(error=>{console.error("Browser failure at",step,error.name);process.exitCode=1;});
