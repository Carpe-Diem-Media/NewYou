const copy = {
  draft: ['Prototype with synthetic data and draft copy', 'Prototipe met sintetiese data en konsepteks'],
  fixtures: ['Prototype controls', 'Prototipekontroles'],
  empty: ['Your cart is empty', 'Jou mandjie is leeg'],
  explore: ['Browse eligible offers', 'Blaai deur beskikbare aanbiedinge'],
  offers: ['Eligible offers', 'Beskikbare aanbiedinge'],
  cart: ['Your cart', 'Jou mandjie'],
  assessment: ['Assessment', 'Assessering'],
  plan: ['Plan', 'Plan'],
  bundle: ['Assessment + Plan', 'Assessering + Plan'],
  add: ['Choose offer', 'Kies aanbieding'],
  preview: ['Preview bundle', 'Bekyk pakket'],
  remove: ['Remove offer', 'Verwyder aanbieding'],
  unavailable: ['This offer is no longer available. Remove it and choose another offer.', 'Hierdie aanbieding is nie meer beskikbaar nie. Verwyder dit en kies ’n ander aanbieding.'],
  allocation: ['The bundle saves ZAR 99.00. Checkout is unavailable until the price of each component is approved.', 'Die pakket bespaar ZAR 99.00. Jy kan eers betaal wanneer die prys van elke komponent goedgekeur is.'],
  summary: ['Purchase summary', 'Aankoopopsomming'],
  total: ['Total', 'Totaal'],
  example: ['Example price', 'Voorbeeldprys'],
  checkout: ['Checkout', 'Betaalpunt'],
  back: ['Back to cart', 'Terug na mandjie'],
  people: ['Payer and recipient', 'Betaler en ontvanger'],
  payer: ['Payer: Alex Example', 'Betaler: Alex Voorbeeld'],
  recipient: ['Recipient: Sam Example', 'Ontvanger: Sam Voorbeeld'],
  email: ['Payer email (sample only)', 'Betaler se e-pos (slegs voorbeeld)'],
  payment: ['Payment', 'Betaling'],
  disclosure: ['This is a once-off payment. You enter card details on Paystack’s hosted page.', 'Dit is ’n eenmalige betaling. Jy voer kaartbesonderhede op Paystack se betaalblad in.'],
  legal: ['Supplier, purchase terms, consumer rights and privacy notices require approved wording before use.', 'Goedgekeurde teks oor die verskaffer, aankoopvoorwaardes, verbruikersregte en privaatheid is nodig voor gebruik.'],
  acknowledge: ['I have reviewed the example purchase details.', 'Ek het die voorbeeld se aankoopbesonderhede nagegaan.'],
  emailError: ['Enter the sample email alex@example.test.', 'Voer die voorbeeld-e-posadres alex@example.test in.'],
  checkError: ['Review the purchase details and tick the box to continue.', 'Gaan die aankoopbesonderhede na en merk die blokkie om voort te gaan.'],
  continue: ['Continue to Paystack', 'Gaan voort na Paystack'],
  progress: ['Checkout progress', 'Betaalvordering'],
  detailsStep: ['Details', 'Besonderhede'],
  reviewStep: ['Review', 'Hersiening'],
  onceOff: ['Once-off digital purchase', 'Eenmalige digitale aankoop'],
  reviewOrder: ['Review your order', 'Gaan jou bestelling na'],
  editDetails: ['Edit checkout details', 'Wysig betaalbesonderhede'],
  nextReview: ['Review order', 'Gaan bestelling na'],
  changeOffer: ['Change offer', 'Verander aanbieding'],
  useSample: ['Use sample email', 'Gebruik voorbeeld-e-posadres'],
  cancel: ['Simulate closing payment', 'Boots sluiting van betaalblad na'],
  timeout: ['Simulate a payment timeout', 'Boots ’n betalingstydverstreking na'],
  cancelledNote: ['The payment page closed. Check the status of the existing purchase here.', 'Die betaalblad het gesluit. Gaan die bestaande aankoop se status hier na.'],
  timeoutNote: ['The handoff timed out. Keep this purchase open while the outcome is checked.', 'Die oorplasing het te lank geneem. Hou hierdie aankoop oop terwyl die uitkoms nagegaan word.'],
  hosted: ['Paystack handoff preview', 'Voorskou van oorplasing na Paystack'],
  hostedNote: ['This local screen simulates leaving NewYou for hosted payment.', 'Hierdie plaaslike skerm boots die oorplasing van NewYou na die betaalblad na.'],
  return: ['Simulate return to NewYou', 'Boots terugkeer na NewYou na'],
  missing: ['Open status without returning', 'Maak status oop sonder terugkeer'],
  status: ['Purchase status', 'Aankoopstatus'],
  pending: ['Verifying payment', 'Ons verifieer jou betaling'],
  ambiguous: ['Payment outcome unresolved', 'Betalingsuitkoms nog onseker'],
  paid: ['Payment verified. Access pending.', 'Betaling geverifieer. Toegang nog hangende.'],
  confirmed: ['Purchase confirmed', 'Aankoop bevestig'],
  pendingBody: ['We’re checking the payment for this purchase. Check again here before taking any further action.', 'Ons gaan die betaling vir hierdie aankoop na. Gaan die status hier na voordat jy verder gaan.'],
  ambiguousBody: ['We can’t confirm the outcome yet. Please don’t pay again. Check this purchase’s status later.', 'Ons kan nog nie die uitkoms bevestig nie. Moet asseblief nie weer betaal nie. Gaan die aankoopstatus later na.'],
  paidBody: ['We have verified payment for this purchase. Check back here for access.', 'Ons het die betaling vir hierdie aankoop geverifieer. Gaan later hier na vir toegang.'],
  assessmentRight: ['Sam has one unused Assessment credit.', 'Sam het een ongebruikte assesseringskrediet.'],
  planRight: ['Sam holds a Plan right. A personalised Plan will appear here only after delivery is confirmed.', 'Sam het ’n Plan-reg. ’n Persoonlike plan sal eers hier verskyn nadat lewering bevestig is.'],
  refresh: ['Check status again', 'Gaan status weer na'],
  checked: ['Status checked. The current status is shown above.', 'Status nagegaan. Die huidige status word hierbo gewys.'],
  fixtureUnavailable: ['Make selected offer unavailable', 'Maak gekose aanbieding onbeskikbaar'],
  reset: ['Reset prototype', 'Begin prototipe oor'],
  returnNote: ['Returned from the simulated payment page.', 'Terug vanaf die nagebootste betaalblad.'],
  missingNote: ['Opened the existing purchase without a payment-page return.', 'Bestaande aankoop oopgemaak sonder terugkeer vanaf die betaalblad.']
};

const offers = { assessment: 24900, plan: 39900, bundle: 54900 };
const statusFixtures = {
  pending: { payment: 'verifying', right: null },
  ambiguous: { payment: 'unresolved', right: null },
  paid: { payment: 'verified', right: null },
  confirmed: { payment: 'verified', right: { assessment: 'available_unused', plan: 'held_unconsumed' } }
};
const outcomes = Object.keys(statusFixtures);
const app = document.querySelector('#app');
const controls = document.querySelector('#controls');
const language = document.querySelector('#language');
const keys = new URLSearchParams(location.hash.slice(1));
let locale = keys.get('lang') === 'af' ? 'af' : 'en';
let page = keys.get('page') === 'status' ? 'status' : 'empty';
let item = keys.get('item') === 'plan' ? 'plan' : 'assessment';
let outcome = outcomes.includes(keys.get('outcome')) ? keys.get('outcome') : 'pending';
const entryMessages = { return: 'returnNote', missing: 'missingNote', cancel: 'cancelledNote', timeout: 'timeoutNote' };
let origin = Object.hasOwn(entryMessages, keys.get('origin')) ? keys.get('origin') : 'return';
let sampleEntered = false;
let reviewed = false;
let unavailable = false;
const t = key => copy[key][locale === 'af' ? 1 : 0];
const money = cents => new Intl.NumberFormat(locale === 'af' ? 'af-ZA' : 'en-ZA', {
  style: 'currency', currency: 'ZAR', currencyDisplay: 'code'
}).format(cents / 100);
const button = (action, label, primary = false) =>
  `<button type="button" data-action="${action}"${primary ? ' class="primary"' : ''}>${t(label)}</button>`;
const heading = key => `<h1 tabindex="-1">${t(key)}</h1>`;
const available = () => !unavailable && item !== 'bundle';

function summary() {
  return `<aside aria-labelledby="summary"><h2 id="summary">${t('summary')}</h2>
    <div class="line summary-item"><span><strong>${t(item)}</strong><small>${t('onceOff')}</small></span><span>${money(offers[item])}</span></div>
    <div class="line total"><span>${t(available() ? 'total' : 'example')}</span><span>${money(offers[item])}</span></div>
  </aside>`;
}

function progress(current) {
  const steps = ['detailsStep', 'reviewStep', 'payment'];
  return `<ol class="progress" aria-label="${t('progress')}">${steps.map(step =>
    `<li${step === current ? ' aria-current="step"' : ''}>${t(step)}</li>`
  ).join('')}</ol>`;
}

function checkout() {
  return `<div class="grid checkout-layout"><section>${progress('detailsStep')}${heading('checkout')}<form novalidate>
    <fieldset><legend>${t('people')}</legend>
      <p>${t('payer')}<br>${t('recipient')}</p>
      <label for="email">${t('email')}</label>
      <input id="email" type="email" required autocomplete="off" aria-describedby="email-error" value="${sampleEntered ? 'alex@example.test' : ''}">
      <div class="actions">${button('use-sample', 'useSample')}</div>
      <p id="email-error" class="error" role="alert"></p>
    </fieldset>
    <fieldset><legend>${t('payment')}</legend><p>${t('disclosure')}</p>
      <details><summary>${t('legal')}</summary><p class="muted">${t('draft')}</p></details>
      <label class="check"><input id="review" type="checkbox" required aria-describedby="review-error"${reviewed ? ' checked' : ''}><span>${t('acknowledge')}</span></label>
      <p id="review-error" class="error" role="alert"></p>
    </fieldset>
    <div class="actions"><button type="submit" class="primary">${t('nextReview')}</button>${button('cart', 'back')}</div>
  </form></section>${summary()}</div>`;
}

function reviewOrder() {
  return `<div class="grid checkout-layout"><section>${progress('reviewStep')}${heading('reviewOrder')}
    <h2>${t('people')}</h2>
    <p>${t('payer')}<br>alex@example.test<br>${t('recipient')}</p>
    <h2>${t('payment')}</h2>
    <p>${t('disclosure')}</p>
    <p class="muted">${t('legal')}</p>
    <div class="actions">${button('hosted', 'continue', true)}${button('checkout', 'editDetails')}</div>
  </section>${summary()}</div>`;
}

function status() {
  const fixture = statusFixtures[outcome];
  const confirmed = fixture.payment === 'verified' && Boolean(fixture.right?.[item]);
  const detail = confirmed ? item + 'Right' : outcome + 'Body';
  return `${heading('status')}<div class="grid"><section>
    <p class="muted">${t(entryMessages[origin])}</p>
    <h2>${t(outcome)}</h2><p>${t(detail)}</p>
    ${confirmed ? '' : button('refresh', 'refresh', true)}
    <p id="feedback" role="status"></p>
  </section>${summary()}</div>`;
}

function render(focus = true) {
  const params = new URLSearchParams({ lang: locale });
  if (page === 'status') {
    for (const [key, value] of Object.entries({ page, item, outcome, origin })) params.set(key, value);
  }
  history.replaceState(null, '', '#' + params);
  document.documentElement.lang = locale;
  document.querySelector('#draft').textContent = t('draft');
  document.querySelector('#fixtures').textContent = t('fixtures');
  language.textContent = locale === 'af' ? 'English' : 'Afrikaans';
  language.lang = locale === 'af' ? 'en' : 'af';
  const screens = {
    empty: () => `<section class="empty">${heading('empty')}${button('offers', 'explore', true)}</section>`,
    offers: () => `${heading('offers')}<section>${Object.keys(offers).map(key =>
      `<div class="line"><div><h2>${t(key)}</h2><span>${money(offers[key])}</span></div>${button('choose-' + key, key === 'bundle' ? 'preview' : 'add')}</div>`
    ).join('')}</section>`,
    cart: () => `${heading('cart')}<div class="grid"><section>
      <div class="line"><h2>${t(item)}</h2>${button('remove', 'remove')}</div>
      ${item === 'bundle' ? `<p>${t('allocation')}</p>` : ''}
      ${unavailable ? `<p class="error" role="status">${t('unavailable')}</p>` : ''}
      <div class="actions">${available() ? button('checkout', 'checkout', true) + button('offers', 'changeOffer') : button('offers', 'explore', true)}</div>
    </section>${summary()}</div>`,
    checkout,
    review: reviewOrder,
    hosted: () => `<div class="grid checkout-layout"><section>${progress('payment')}${heading('hosted')}<p>${t('hostedNote')}</p><div class="actions">
      ${button('return', 'return', true)}${button('missing', 'missing')}${button('cancel', 'cancel')}${button('timeout', 'timeout')}</div></section>${summary()}</div>`,
    status
  };
  document.body.classList.toggle('checkout-page', ['checkout', 'review', 'hosted'].includes(page));
  app.innerHTML = screens[page]();
  controls.innerHTML = `<div class="actions">
    ${page === 'cart' && !unavailable ? button('unavailable', 'fixtureUnavailable') : ''}
    ${page === 'status' ? outcomes.map(key => button('outcome-' + key, key)).join('') : ''}
    ${button('empty', 'reset')}
  </div>`;
  if (focus) app.querySelector('h1').focus();
}

document.addEventListener('click', event => {
  const action = event.target.closest('[data-action]')?.dataset.action;
  if (event.target === language) {
    if (page === 'checkout') rememberDetails();
    locale = locale === 'en' ? 'af' : 'en';
    render(false);
  }
  if (!action) return;
  if (action === 'use-sample') {
    const email = document.querySelector('#email');
    email.value = 'alex@example.test';
    email.removeAttribute('aria-invalid');
    document.querySelector('#email-error').textContent = '';
    email.focus();
    return;
  }
  if (action === 'refresh') {
    document.querySelector('#feedback').textContent = t('checked');
    return;
  }
  if (action.startsWith('choose-')) {
    sampleEntered = false;
    reviewed = false;
    item = action.slice(7);
    unavailable = false;
    page = 'cart';
  } else if (action.startsWith('outcome-')) {
    outcome = action.slice(8);
  } else if (Object.hasOwn(entryMessages, action)) {
    origin = action;
    outcome = action === 'timeout' || action === 'cancel' ? 'ambiguous' : 'pending';
    page = 'status';
  } else if (action === 'unavailable') {
    unavailable = true;
  } else {
    if (page === 'checkout') rememberDetails();
    page = action === 'remove' ? 'empty' : action;
  }
  render();
});

function rememberDetails() {
  sampleEntered = document.querySelector('#email').value.trim() === 'alex@example.test';
  reviewed = document.querySelector('#review').checked;
}

app.addEventListener('submit', event => {
  event.preventDefault();
  const email = document.querySelector('#email');
  const review = document.querySelector('#review');
  const fields = [
    [email, email.value.trim() === 'alex@example.test', 'emailError'],
    [review, review.checked, 'checkError']
  ];
  let firstInvalid;
  for (const [field, valid, key] of fields) {
    field.setAttribute('aria-invalid', String(!valid));
    document.querySelector(`#${field.id}-error`).textContent = valid ? '' : t(key);
    if (!valid) firstInvalid ??= field;
  }
  if (firstInvalid) {
    firstInvalid.focus();
    return;
  }
  rememberDetails();
  page = 'review';
  render();
});

render(false);
