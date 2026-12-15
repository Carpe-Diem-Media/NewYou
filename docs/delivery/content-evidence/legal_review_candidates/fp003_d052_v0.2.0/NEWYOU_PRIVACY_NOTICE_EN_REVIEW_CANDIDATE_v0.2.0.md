# NewYou Privacy Notice — English review candidate v0.2.0

**Status:** DRAFT / NOT PROFESSIONALLY APPROVED / NOT ACTIVE / NOT FOR PUBLICATION<br>
**Candidate ID:** `NEWYOU-PRIVACY-EN-RC-0.2.0`<br>
**Language:** English only. Governing legal document under DEC-316.<br>
**Authority:** Product Law v1.22.0 privacy, consent, deletion and export sections; DEC-221, DEC-223, DEC-231, DEC-232, DEC-240, DEC-241, DEC-243, DEC-293, DEC-301, DEC-304, DEC-316, DEC-331 (Commerce receives no answers or scores). Supersedes Privacy Notice candidate v0.1.0 as the current review draft.<br>
**Does not replace:** `content_media/legal_baselines/NEWYOU-PRIVACY-EN-DEV-BASELINE-2026-10-27-001.html`, which is immutable.

> The provider facts below were checked against the repository on 2026-12-08. Where something was **not found**, this candidate does not assume it, and that includes cross-border transfer. Square-bracketed items are open.

## 1. Responsible party

[SUPPLIER LEGAL NAME, REGISTRATION, ADDRESS]. This is pending OQ-001.

Information Officer: [NAME / CONTACT], registered with the Information Regulator: [STATUS]. This is professional gate G-02.

## 2. What we collect and why

| Category | Examples | Purpose | Lawful basis (POPIA s11), for counsel to confirm |
|---|---|---|---|
| Account | name, email, sign-in records | provide the account, security, recovery | contract; legitimate interest (security) |
| Order and payment | items, amounts, payment status and references from Paystack, refund records | sell, refund, account for and resolve disputes | contract; legal obligation (tax and accounting) |
| Assessment answers and reports | questionnaire answers, scores, report | provide the Assessment you bought | contract; [special PI assessment, G-02] |
| Health information, where offered | as consented | personalisation, where you consent | **separate explicit consent** (POPIA s26–27, s32 as applicable) |
| Consents and legal acceptances | version, time, party | prove what you agreed to | legal obligation; legitimate interest |
| Technical and diagnostic | error reports (DEV only today), security logs | keep the service working and secure | legitimate interest |
| Product measurement | first-party usage events | improve the service | [consent or legitimate interest, G-02] |
| Marketing | contact preferences | send marketing only with permission | consent (POPIA s69) |

**Purpose separation.** The payment and refund functions receive only what they need: purchase, payment and right-state facts, plus the minimum owner attestation that a final submission or delivery occurred. They never receive your answers, scores or report (DEC-331).

**Minimisation.** We collect health information only where it is needed and you have consented.

**Accuracy.** We take reasonable steps to keep personal information accurate, complete, not misleading and updated where its use requires. You may ask us to correct information under section 7.

## 3. Automated processing

Plans are produced by a deterministic, versioned rule engine from your Assessment. A person can review this, and members with high-risk indications get no automated personalised plan. [POPIA s71 assessment: whether any decision has legal or similarly significant effect. Professional gate G-02.]

## 4. Who we share with (operators)

| Operator | Function | Status in repository | Location |
|---|---|---|---|
| Paystack | payments and refunds | selected (DEC-292) | [NOT FOUND, confirm] |
| Email provider | account and transactional email | **not selected** (OQ-036) | n/a |
| Error monitoring (Sentry) | diagnostics | enabled in development only, with scrubbing; no production exporter | [NOT FOUND] |
| Hosting and object storage | infrastructure | **not selected** | n/a |
| Edge network (intended: Cloudflare) | delivery and security | intended, not configured | [NOT FOUND] |

Each operator needs a written agreement under POPIA ss20–21 before production use. [CROSS-BORDER TRANSFER (POPIA s72): we determine this only after confirming each provider's processing locations. No transfer is asserted here.]

## 5. Direct marketing

We send electronic direct marketing only if the applicable consent, existing-customer, opt-out and other legal conditions are met. This includes POPIA s69 and any applicable Consumer Protection Act direct-marketing and opt-out registry requirements. Every message must identify the sender and provide an effective opt-out. [ACTUAL CHANNELS, CONSENT BASIS, PRE-EMPTIVE-BLOCK CHECKS, DIRECT-MARKETER REGISTRATION AND REQUIRED REGISTRY CLEANSING: confirm applicability and process before any direct marketing is enabled. No channel or registration status is asserted here.] Withdrawal stops marketing where the law requires it (DEC-301).

## 6. Retention

We keep each category only as long as its purpose requires, under versioned per-category policies (DEC-243). We keep financial, tax, refund and dispute records for the periods the law requires (DEC-231). [CATEGORY RETENTION PERIODS: OQ-029 / OQ-009, LEGAL REVIEW. No periods are stated until approved.]

Fixed periods that already exist in Product Law:
- 30-day recoverable account closure;
- a 14-day window to cancel a full-deletion request.

## 7. Your rights

You may:
- ask what information we hold;
- ask for a copy or an export;
- ask us to correct information (we make corrections as additive records);
- ask us to delete information, subject to legal retention;
- object to processing;
- withdraw consent;
- complain to us or to the Information Regulator ([REGULATOR CONTACT DETAILS]).

Full deletion reaches our operators. Encrypted backups expire under [BACKUP EXPIRY, DEC-239 OPEN].

## 8. Security

[SECURITY MEASURES SUMMARY, POPIA s19.] We will notify you and the Regulator of a security compromise as POPIA s22 requires.

## 9. Prior authorisation and impact assessment

[POPIA s57 prior-authorisation determination and the personal information impact assessment. Professional gate G-02. See the review register.]

## 10. Changes

Each version is kept unchanged once published. We tell you about material changes.
