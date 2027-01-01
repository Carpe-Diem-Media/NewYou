import assert from "node:assert/strict"
import test from "node:test"
import {bmi, measurement} from "../../assets/js/bmi_preview.js"

test("BMI converts centimetres to metres and retains precision for display", () => {
  assert.equal(bmi(170, 70), 70 / (1.7 ** 2))
  assert.equal(bmi(200, 80), 20)
  assert.equal(measurement(" 72,5 "), 72.5)
  assert.equal(measurement("172.5"), 172.5)
})

test("invalid measurements never become zero, partial or non-finite numbers", () => {
  for (const value of ["", " ", "0", "-1", "175cm", "1,2.3", "1e3", "Infinity", "9".repeat(400)]) {
    assert.equal(measurement(value), null, value)
  }
})
