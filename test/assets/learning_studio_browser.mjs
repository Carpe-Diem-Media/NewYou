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
  protocolTimeout: 20000,
})

try {
  const page = await browser.newPage()
  page.setDefaultTimeout(5000)
  await page.goto(`${base}/dev/learn`)
  await page.waitForSelector(".phx-connected")
  const assertMainLandmark = async current => assert.equal(await current.evaluate(() =>
    document.querySelectorAll("main, [role=main]").length === 1 &&
    document.querySelector("main#workspace") !== null &&
    document.querySelector("main main") === null), true, "Learning has one unnested main landmark")
  await assertMainLandmark(page)
  await page.click('nav [phx-value-screen="studio"]')
  await page.waitForSelector("#learn-create")
  await assertMainLandmark(page)
  await page.click("#learn-create")
  await page.waitForSelector("#learn-editor")
  await assertMainLandmark(page)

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
      await page.waitForSelector('#learning #desk[lang="af"]')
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
        const accessibility = await page.$eval(input, field => {
          const alert = document.getElementById("learning-error")
          return {
            uniqueAlert: Boolean(alert?.getAttribute("role") === "alert" &&
              document.querySelectorAll("#learning-error").length === 1),
            associatedLabel: [...(field.labels || [])].some(label => label.control === field),
            fieldLinked: field.getAttribute("aria-describedby") === alert?.id,
            formLinked: field.form?.getAttribute("aria-describedby") === alert?.id,
            groupInvalid: field.form?.getAttribute("aria-invalid") === "true",
            individualInvalid: field.getAttribute("aria-invalid") === "true"
          }
        })
        console.log("Studio accessibility witness", JSON.stringify({lang, field: name, action, accessibility}))
        assert.deepEqual(accessibility, {uniqueAlert: true, associatedLabel: true, fieldLinked: true,
          formLinked: true, groupInvalid: true, individualInvalid: name === "title"})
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
      document.querySelector("#learn-editor .studio-title")?.textContent.trim() === title ||
      Boolean(document.querySelector(player) || document.querySelector(manage)), {}, savedTitle, playerSelector, manageSelector)
    assert.ok(await page.$(editorForm), "Enter must save and stay in the editor")
    assert.equal(await page.$(playerSelector), null)
    assert.equal(await page.$(manageSelector), null)
    assert.equal(await page.$eval("#learn-editor .studio-title", el => el.textContent.trim()), savedTitle)

    const previewTitle = `Immediate Preview ${lang}`
    await replaceInput("title", previewTitle)
    await assertEditorAction("preview")
    await page.waitForSelector(playerSelector)
    await assertMainLandmark(page)
    assert.equal(await page.$eval(".learn-player-path h2", el => el.textContent.trim()), previewTitle)
    await page.click('[phx-click="edit"]')
    await page.waitForSelector(editorForm)

    const publishTitle = `Immediate Publish ${lang}`
    await replaceInput("title", publishTitle)
    await assertEditorAction("publish")
    await page.waitForSelector(manageSelector)
    await assertMainLandmark(page)
    assert.equal(await page.$eval(`${manageSelector} h2`, el => el.textContent.trim()), publishTitle)
  }
  console.log("Studio preserved incomplete numbers and blank covers on Preview and Publish")
  console.log("Studio header actions submit current fields in English and Afrikaans; implicit Enter stays in Save")

  const navigateManage = async current => {
    await activateManageTab(current, "navigate-management")
    const enrolments = 'nav [phx-value-screen="enrolments"]'
    if (!await current.$(enrolments)) {
      await current.click('nav [phx-value-screen="manage"]')
      await current.waitForSelector(enrolments, {visible: true})
    }
    await current.click(enrolments)
    await current.waitForSelector("#learning-management")
    await current.waitForSelector('form[phx-submit="manage-add"]')
    await assertMainLandmark(current)
  }
  const addForm = 'form[phx-submit="manage-add"]'
  const rosterRow = '#learning-management form[phx-submit="manage-add"] + details li'
  const manageAlert = "#learning-management [role=alert]"
  const manageMessages = {
    invalid: "Voer ’n denkbeeldige naam en ’n adres wat op @example.test eindig in.",
    duplicate: "Daardie leerder is reeds op die lys.",
    stale: "Kon nie stoor nie. Herlaai vir die nuutste weergawe."
  }
  const activateManageTab = async (current, stage) => {
    // Model the user's actual tab switch. Hidden-tab default rAF polling can
    // stall even while a form becomes ready; do not increase any timeout.
    console.log("Manage tab activation", JSON.stringify({stage, phase: "bring-to-front"}))
    await current.bringToFront()
    await current.waitForFunction(() => document.visibilityState === "visible")
    const visible = await current.evaluate(() => document.visibilityState === "visible")
    console.log("Manage tab visibility", JSON.stringify({stage, visible}))
    assert.equal(visible, true, `Manage ${stage} must operate on the foreground-visible tab`)
  }
  const waitManageReady = current => current.waitForFunction(selector => {
    const form = document.querySelector(selector)
    return Boolean(form && !form.classList.contains("phx-submit-loading") &&
      [...form.elements].every(control => !control.disabled && !control.readOnly))
  }, {}, addForm)
  const hasRosterRow = (current, name, email) => current.$$eval(
    rosterRow, (rows, expected) => rows.some(row => row.textContent.trim() === expected), `${name} · ${email}`)
  const rosterEmailCount = (current, email) => current.$$eval(
    rosterRow, (rows, email) => rows.filter(row => row.textContent.trim().endsWith(` · ${email}`)).length, email)
  const assertRoster = async (current, name, email, present) => {
    assert.equal(await hasRosterRow(current, name, email), present)
    assert.equal(await rosterEmailCount(current, email), present ? 1 : 0)
  }

  const addLearner = async (current, stage, name, email, expected) => {
    // Wait only for the *prior* submit to unlock the form. Never skip a validation,
    // stale-write or retry outcome and never wait for a Studio pending-change event.
    await activateManageTab(current, stage)
    console.log("Manage stage", JSON.stringify({stage, phase: "prior-unlock"}))
    await waitManageReady(current)
    const formId = await current.$eval(addForm, form => form.id)
    for (const [key, value] of [["name", name], ["email", email]]) {
      const selector = `${addForm} [name="${key}"]`
      await current.click(selector)
      await current.keyboard.down("Control")
      await current.keyboard.press("a")
      await current.keyboard.up("Control")
      await current.keyboard.press("Backspace")
      await current.keyboard.type(value)
      assert.equal(await current.$eval(selector, (el, expectedValue) => el.value === expectedValue && el.validity.valid, value),
        true, `Manage ${stage} actual ${key} input must match and be natively valid`)
    }
    const before = await current.$eval(addForm, (form, name, email) => ({
      nameMatches: form.elements.namedItem("name")?.value === name,
      emailMatches: form.elements.namedItem("email")?.value === email,
      valid: form.matches(":valid"),
      unlocked: !form.classList.contains("phx-submit-loading") &&
        [...form.elements].every(control => !control.disabled && !control.readOnly)
    }), name, email)
    console.log("Manage input witness", JSON.stringify({stage, before}))
    assert.deepEqual(before, {nameMatches: true, emailMatches: true, valid: true, unlocked: true})
    await current.$eval(addForm, (form, name, email) => {
      window.__learningManageSubmit = null
      form.addEventListener("submit", event => {
        // Store booleans only; neither raw input values nor workspace contents.
        window.__learningManageSubmit = {
          nameMatches: form.elements.namedItem("name")?.value === name,
          emailMatches: form.elements.namedItem("email")?.value === email,
          valid: form.matches(":valid"),
          addSubmitter: event.submitter === form.querySelector("button")
        }
      }, {capture: true, once: true})
    }, name, email)
    await current.click(`${addForm} button`)
    let waitFailed = false
    try {
      await current.waitForFunction((formSelector, rowSelector, alertSelector, name, email, expected, messages) => {
        const form = document.querySelector(formSelector)
        const rows = [...document.querySelectorAll(rowSelector)].map(element => element.textContent.trim())
        const row = rows.includes(`${name} · ${email}`)
        const emailCount = rows.filter(text => text.endsWith(` · ${email}`)).length
        const error = document.querySelector(alertSelector)?.textContent.trim()
        const ready = form && !form.classList.contains("phx-submit-loading") &&
          [...form.elements].every(control => !control.disabled && !control.readOnly)
        return Boolean(window.__learningManageSubmit && ready &&
          (expected === "added" ? row && emailCount === 1 && !error :
            emailCount === 0 && error === messages[expected]))
      }, {}, addForm, rosterRow, manageAlert, name, email, expected, manageMessages)
    } catch (_) {
      waitFailed = true
    }
    const result = await current.evaluate((formSelector, rowSelector, alertSelector, name, email, formId, messages) => {
      const form = document.querySelector(formSelector)
      const error = document.querySelector(alertSelector)?.textContent.trim()
      const rows = [...document.querySelectorAll(rowSelector)].map(element => element.textContent.trim())
      const row = rows.includes(`${name} · ${email}`)
      const emailCount = rows.filter(text => text.endsWith(` · ${email}`)).length
      const unlocked = Boolean(form && !form.classList.contains("phx-submit-loading") &&
        [...form.elements].every(control => !control.disabled && !control.readOnly))
      return {
        submit: window.__learningManageSubmit,
        outcome: {
          row, emailCount, unlocked, formChanged: Boolean(form && form.id !== formId),
          error: !error ? "none" : Object.keys(messages).find(key => messages[key] === error) || "other"
        }
      }
    }, addForm, rosterRow, manageAlert, name, email, formId, manageMessages)
    console.log("Manage submit witness", JSON.stringify({stage, expected, waitFailed, result}))
    assert.deepEqual(result.submit, {nameMatches: true, emailMatches: true, valid: true, addSubmitter: true},
      `Manage ${stage} actual submit must carry both intended inputs and submitter`)
    assert.deepEqual(result.outcome, expected === "added" ?
      {row: true, emailCount: 1, unlocked: true, formChanged: true, error: "none"} :
      {row: false, emailCount: 0, unlocked: true, formChanged: false, error: expected},
      `Manage ${stage} must reach the exact expected acknowledged roster/error state`)
    assert.equal(waitFailed, false, `Manage ${stage} must reach its result before the existing timeout`)

    const accessibility = await current.$eval(addForm, form => {
      const error = document.getElementById("learning-error")
      const fields = ["name", "email"].map(name => {
        const input = form.elements.namedItem(name)
        return {
          label: [...(input.labels || [])].some(label => label.control === input),
          linked: Boolean(error && input.getAttribute("aria-describedby") === error.id),
          invalid: input.getAttribute("aria-invalid") === "true"
        }
      })
      return {
        uniqueAlert: Boolean(error?.getAttribute("role") === "alert" &&
          document.querySelectorAll("#learning-error").length === 1),
        formLinked: Boolean(error && form.getAttribute("aria-describedby") === error.id),
        groupInvalid: form.getAttribute("aria-invalid") === "true",
        fields
      }
    })
    console.log("Manage accessibility witness", JSON.stringify({stage, accessibility}))
    const invalidGroup = expected === "invalid"
    assert.deepEqual(accessibility, {
      uniqueAlert: expected !== "added",
      formLinked: expected !== "added",
      groupInvalid: invalidGroup,
      fields: [
        {label: true, linked: invalidGroup, invalid: false},
        {label: true, linked: invalidGroup, invalid: false}
      ]
    })
  }

  await navigateManage(page)
  await page.waitForSelector('#learning #desk[lang="af"]')
  await addLearner(page, "invalid-address", "Invalid address", "sample@example.invalid", "invalid")
  await addLearner(page, "valid-after-rejection", "Before", "before@example.test", "added")

  // A second tab in the same browser intentionally retains an older committed
  // workspace version. Explicitly witness each substep rather than classifying
  // a generic timeout as evidence of a stale-write rejection.
  console.log("Manage stale substep", JSON.stringify({phase: "new-tab"}))
  const stale = await browser.newPage()
  try {
    stale.setDefaultTimeout(5000)
    console.log("Manage stale substep", JSON.stringify({phase: "navigate-entry"}))
    await activateManageTab(stale, "stale-entry")
    await stale.goto(`${base}/dev/learn`)
    await stale.waitForSelector(".phx-connected")
    console.log("Manage stale substep", JSON.stringify({phase: "navigate-management"}))
    await navigateManage(stale)
    await stale.waitForSelector('#learning #desk[lang="af"]')
    await waitManageReady(stale)
    await assertRoster(stale, "Before", "before@example.test", true)
    await assertRoster(stale, "Winning change", "winner@example.test", false)
    console.log("Manage stale substep", JSON.stringify({phase: "winner-write"}))
    await addLearner(page, "winning-change", "Winning change", "winner@example.test", "added")
    await activateManageTab(stale, "stale-before-rejected-write")
    await assertRoster(stale, "Winning change", "winner@example.test", false)
    console.log("Manage stale substep", JSON.stringify({phase: "stale-write"}))
    await addLearner(stale, "stale-rejected", "Stale change", "stale@example.test", "stale")
    await activateManageTab(page, "winner-after-stale-rejection")
    await assertRoster(page, "Winning change", "winner@example.test", true)
    await assertRoster(page, "Stale change", "stale@example.test", false)
    console.log("Manage stale substep", JSON.stringify({phase: "reload"}))
    await activateManageTab(stale, "stale-before-reload")
    await stale.reload()
    await stale.waitForSelector(".phx-connected")
    await navigateManage(stale)
    await stale.waitForSelector('#learning #desk[lang="af"]')
    await waitManageReady(stale)
    await assertRoster(stale, "Winning change", "winner@example.test", true)
    await assertRoster(stale, "Stale change", "stale@example.test", false)
    console.log("Manage stale substep", JSON.stringify({phase: "retry"}))
    await addLearner(stale, "retry-after-reload", "Retried change", "stale@example.test", "added")
  } finally {
    await stale.close()
  }
  console.log("Afrikaans Manage validation and stale recovery preserve the exact message and committed roster")
} finally {
  await browser.close()
}
