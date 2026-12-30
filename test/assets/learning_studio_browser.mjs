// Run against a loopback TEST preview using external browser tooling.
import assert from "node:assert/strict"
import {createRequire} from "node:module"
import {resolve} from "node:path"

const require = createRequire(resolve(process.env.BROWSER_TOOLS_ROOT || ".", "package.json"))
const puppeteer = require("puppeteer-core")
const base = process.env.DESIGN_SYSTEM_URL || "http://localhost:4827"
assert.ok(["localhost", "127.0.0.1"].includes(new URL(base).hostname))
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || "/usr/bin/google-chrome",
  headless: true,
})

try {
  const page = await browser.newPage()
  page.setDefaultTimeout(5000)
  await page.goto(`${base}/dev/learn`)
  await page.waitForSelector(".phx-connected")
  await page.click('nav [phx-value-screen="studio"]')
  await page.waitForSelector("#learn-create")
  await page.click("#learn-create")
  await page.waitForSelector("#learn-editor")

  const editorForm = '#learn-editor form[phx-submit="editor-save"]'
  const actionButton = action => `#learn-editor button[name="intent"][value="${action}"]`
  const errorSelector = ".learn-error[role=alert]"
  const playerSelector = "#learn-player"
  const manageSelector = 'form[phx-submit="manage-create"]'

  const replaceInput = async (name, value) => {
    const input = `#learn-editor input[name="${name}"]`
    await page.click(input)
    await page.keyboard.down("Control")
    await page.keyboard.press("a")
    await page.keyboard.up("Control")
    await page.keyboard.press("Backspace")
    if (value) await page.keyboard.type(value)
    // Prove what the actual input contains, but do not wait for phx-change acknowledgement.
    assert.equal(await page.$eval(input, el => el.value), value)
    return input
  }

  const assertEditorAction = async action => {
    const info = await page.$eval(editorForm, form => {
      const buttons = [...document.querySelectorAll('button[type="submit"]')].filter(b => b.form === form)
      return {
        defaultSave: buttons[0]?.hidden && getComputedStyle(buttons[0]).display === "none" &&
          !buttons[0].name && !buttons[0].formNoValidate,
        actions: buttons.filter(b => b.name === "intent").map(b => [b.value, b.formNoValidate])
      }
    })
    assert.ok(info.defaultSave, "implicit Enter must retain Save as the default submitter")
    assert.deepEqual(info.actions, [["preview", true], ["publish", true]])
    await page.click(actionButton(action))
  }

  const waitForActionOutcome = async () => page.waitForFunction(
    (error, player, manage) => Boolean(document.querySelector(error) || document.querySelector(player) || document.querySelector(manage)),
    {}, errorSelector, playerSelector, manageSelector)

  for (const [lang, courseError, titleError] of [
    ["en", "Check the duration and cover URL.", "Enter a title."],
    ["af", "Gaan die duur en voorbladbeeld se URL na.", "Voer ’n titel in."]
  ]) {
    if (lang === "af") {
      await page.click('nav [phx-value-screen="studio"]')
      await page.waitForSelector('.learn-grid article:first-child [phx-click="edit"]')
      await page.click('.learn-grid article:first-child [phx-click="edit"]')
      await page.waitForSelector(editorForm)
      await page.click(".learn-language")
      await page.waitForSelector('.learn-shell[lang="af"]')
    }

    for (const [name, edit, error] of [["duration", "2e", courseError], ["cover", "", courseError], ["title", "", titleError]]) {
      const selector = `#learn-editor input[name="${name}"]`
      const original = await page.$eval(selector, el => el.value)
      for (const action of ["preview", "publish"]) {
        await page.waitForSelector(errorSelector, {hidden: true})
        const formId = await page.$eval(editorForm, form => form.id)
        await page.$eval(editorForm, (form, field, expected) => {
          // Capture only boolean/intent evidence; never retain raw form or workspace values.
          window.__learningActionWitness = null
          form.addEventListener("submit", event => {
            window.__learningActionWitness = {
              currentFieldMatches: form.elements.namedItem(field)?.value === expected,
              intent: event.submitter?.name === "intent" ? event.submitter.value : null,
              pendingAcknowledged: Boolean(document.querySelector('[phx-click="editor-discard"]'))
            }
          }, {capture: true, once: true})
        }, name, edit)
        const input = await replaceInput(name, edit)
        await assertEditorAction(action)
        await waitForActionOutcome()
        const witness = await page.evaluate(() => window.__learningActionWitness)
        const outcome = await page.evaluate((editor, alert, player, manage) => ({
          editor: Boolean(document.querySelector(editor)),
          alert: Boolean(document.querySelector(alert)),
          player: Boolean(document.querySelector(player)),
          manage: Boolean(document.querySelector(manage))
        }), editorForm, errorSelector, playerSelector, manageSelector)
        console.log("Studio immediate action witness", JSON.stringify({lang, field: name, action, witness, outcome}))
        assert.equal(witness?.currentFieldMatches, true, "submitted form must carry the actual edit")
        assert.equal(witness?.intent, action, "actual submitter must select the requested action")
        assert.deepEqual(outcome, {editor: true, alert: true, player: false, manage: false},
          `${lang} ${action} must reject the actual invalid ${name}`)
        assert.equal(await page.$eval(errorSelector, el => el.textContent.trim()), error)
        assert.equal(await page.$eval(input, el => el.value), edit)
        await page.click("[phx-click=editor-discard]")
        await page.waitForFunction((selector, id, alert) => {
          const form = document.querySelector(selector)
          return form && form.id !== id && !document.querySelector(alert) &&
            !document.querySelector('[phx-click="editor-discard"]')
        }, {}, editorForm, formId, errorSelector)
        assert.equal(await page.$eval(input, el => el.value), original)
      }
    }

    const savedTitle = `Enter saves ${lang}`
    await replaceInput("title", savedTitle)
    await page.keyboard.press("Enter")
    await page.waitForFunction((title, player, manage) =>
      document.querySelector("#learn-editor h1")?.textContent.trim() === title ||
      Boolean(document.querySelector(player) || document.querySelector(manage)), {}, savedTitle, playerSelector, manageSelector)
    assert.ok(await page.$(editorForm), "Enter must save and stay in the editor")
    assert.equal(await page.$(playerSelector), null)
    assert.equal(await page.$(manageSelector), null)
    assert.equal(await page.$eval("#learn-editor h1", el => el.textContent.trim()), savedTitle)

    const previewTitle = `Immediate Preview ${lang}`
    await replaceInput("title", previewTitle)
    await assertEditorAction("preview")
    await page.waitForSelector(playerSelector)
    assert.equal(await page.$eval(".learn-player-path h2", el => el.textContent.trim()), previewTitle)
    await page.click('[phx-click="edit"]')
    await page.waitForSelector(editorForm)

    const publishTitle = `Immediate Publish ${lang}`
    await replaceInput("title", publishTitle)
    await assertEditorAction("publish")
    await page.waitForSelector(manageSelector)
    assert.equal(await page.$eval(`${manageSelector} h2`, el => el.textContent.trim()), publishTitle)
  }
  console.log("Studio preserved incomplete numbers and blank covers on Preview and Publish")
  console.log("Studio header actions submit current fields in English and Afrikaans; implicit Enter stays in Save")

  const navigateManage = async current => {
    await current.click('nav [phx-value-screen="manage"]')
    await current.waitForSelector("#learning-management")
  }
  const addLearner = async (current, name, email) => {
    const form = 'form[phx-submit="manage-add"]'
    for (const [key, value] of [["name", name], ["email", email]]) {
      const selector = `${form} [name="${key}"]`
      await current.click(selector, {clickCount: 3})
      await current.keyboard.press("Backspace")
      await current.keyboard.type(value)
    }
    await current.click(`${form} button`)
  }
  const manageText = async (current, selector, text) => current.waitForFunction(
    (selector, text) => [...document.querySelectorAll(`#learning-management ${selector}`)]
      .some(element => element.textContent.includes(text)), {}, selector, text)

  await navigateManage(page)
  await page.waitForSelector('.learn-shell[lang="af"]')
  await addLearner(page, "Invalid address", "sample@example.invalid")
  await manageText(page, "[role=alert]", "Voer ’n denkbeeldige naam en ’n adres wat op @example.test eindig in.")
  await addLearner(page, "Before", "before@example.test")
  await manageText(page, "li", "before@example.test")

  // The second browser tab intentionally retains an older workspace version.
  const stale = await browser.newPage()
  stale.setDefaultTimeout(5000)
  await stale.goto(`${base}/dev/learn`)
  await stale.waitForSelector(".phx-connected")
  await navigateManage(stale)
  await stale.waitForSelector('.learn-shell[lang="af"]')
  await addLearner(page, "Winning change", "winner@example.test")
  await manageText(page, "li", "winner@example.test")
  await addLearner(stale, "Stale change", "stale@example.test")
  await manageText(stale, "[role=alert]", "Kon nie stoor nie. Herlaai vir die nuutste weergawe.")
  assert.ok(!(await stale.$eval("#learning-management", el => el.textContent)).includes("stale@example.test"))
  await stale.reload()
  await stale.waitForSelector(".phx-connected")
  await navigateManage(stale)
  await manageText(stale, "li", "winner@example.test")
  assert.ok(!(await stale.$eval("#learning-management", el => el.textContent)).includes("stale@example.test"))
  await addLearner(stale, "Retried change", "stale@example.test")
  await manageText(stale, "li", "stale@example.test")
  await stale.close()
  console.log("Afrikaans Manage validation and stale recovery preserve the exact message and committed roster")
} finally {
  await browser.close()
}
