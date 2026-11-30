# Paystack payment response matrix

WELL-224 applies this catalogue to Voelgoedwinkel SA/ZAR TEST hosted card payments. The table lists documented processor codes and canonical gateway classifications. Neither field supplies payment authority.

- [Gateway catalogue](https://paystack.com/docs/payments/gateway-responses/) lists the 107 card codes below. Codes are strings, including leading zeros. Only `approved` is compatible with success. The two dimensions remain separate even when one is absent.
- [API errors](https://paystack.com/docs/v2/api/errors) documents HTTP 200, 201, 400, 401, 404, 429 and 5xx. HTTP status describes the request. NewYou keeps the bounded HTTP number or a separate transport classification of timeout or unavailable. The API envelope has its own boolean status, plus independent error type and code. Its documented types are `api_error`, `validation_error` and `processor_error`. The provider does not publish an exhaustive endpoint error-code catalogue on that page. NewYou reuses its existing Initialize allowlist of `duplicate_reference`, `transaction_not_found` and `invalid_params`. Other strings are unrecognized. Message and meta are discarded.
- [Transaction statuses](https://paystack.com/docs/v2/gh/payments/concepts/transaction-statuses) defines `success`, `failed`, `abandoned`, `ongoing`, `pending`, `processing`, `queued`, `timeout` and `reversed`. These are provider observations. Only `success` can enter the existing immutable purchase qualification. `timeout` is documented for the Charge API. No observation permits replacement or a grant by itself.
- Missing or null optional codes are `absent`. Wrong types, empty values and oversized strings are `malformed`. Other bounded values are `unrecognized`. These markers never substitute for an observed approval. A supplied incompatible code quarantines an otherwise successful observation.
- [SA TEST fixtures](https://paystack.com/docs/v2/za/developer-tools/integration/test-payments) documents declined and insufficient-funds cards. Published mappings and controlled tests are distinct from genuine TEST observations.

## Documented card and Amex response codes

| Processor code | Canonical gateway classification |
| --- | --- |
| `00` | `approved` |
| `01` | `refer_to_card_issuer` |
| `02` | `refer_to_card_issuer_special` |
| `03` | `invalid_merchant` |
| `04` | `pickup_card` |
| `05` | `do_not_honor` |
| `06` | `processing_error` |
| `07` | `pickup_card_special` |
| `08` | `honour_with_identification` |
| `09` | `processing` |
| `10` | `partial_approval` |
| `11` | `vip_approval` |
| `12` | `invalid_transaction` |
| `13` | `invalid_amount` |
| `14` | `invalid_account_number` |
| `15` | `no_such_issuer` |
| `16` | `approved_update_track_3` |
| `17` | `customer_cancellation` |
| `18` | `customer_dispute` |
| `19` | `reenter_transaction` |
| `20` | `invalid_response` |
| `21` | `no_action_taken` |
| `22` | `suspected_malfunction` |
| `23` | `unacceptable_transaction_fee` |
| `24` | `file_update_not_supported` |
| `25` | `unable_to_locate_record` |
| `26` | `duplicate_file_update` |
| `27` | `file_update_field_edit_error` |
| `28` | `file_temporarily_unavailable` |
| `29` | `file_update_not_successful` |
| `30` | `format_error` |
| `31` | `bank_not_supported` |
| `32` | `completed_partially` |
| `33` | `expired_card` |
| `34` | `suspected_fraud` |
| `35` | `contact_acquirer` |
| `36` | `restricted_card` |
| `37` | `call_acquirer_security` |
| `38` | `pin_tries_exceeded` |
| `39` | `no_credit_account` |
| `40` | `function_not_supported` |
| `41` | `pickup_lost_card` |
| `42` | `no_universal_account` |
| `43` | `pickup_stolen_card` |
| `44` | `no_investment_account` |
| `45` | `account_closed` |
| `46` | `identification_required` |
| `47` | `identification_cross_check_required` |
| `51` | `insufficient_funds` |
| `52` | `no_checking_account` |
| `53` | `no_savings_account` |
| `54` | `expired_card` |
| `55` | `invalid_pin` |
| `56` | `no_card_record` |
| `57` | `transaction_not_permitted_cardholder` |
| `58` | `transaction_not_permitted_terminal` |
| `59` | `suspected_fraud` |
| `60` | `contact_acquirer` |
| `61` | `daily_limit_exceeded` |
| `62` | `restricted_card` |
| `63` | `security_violation` |
| `64` | `original_amount_incorrect` |
| `65` | `withdrawal_frequency_exceeded` |
| `66` | `call_acquirer_security` |
| `67` | `hard_capture` |
| `68` | `response_received_too_late` |
| `69` | `advice_received_too_late` |
| `75` | `pin_tries_exceeded` |
| `76` | `unable_to_locate_previous_message` |
| `77` | `previous_message_inconsistent` |
| `78` | `card_blocked_first_use` |
| `80` | `credit_issuer_unavailable` |
| `81` | `pin_cryptographic_error` |
| `82` | `cvv_verification_failed` |
| `83` | `unable_to_verify_pin` |
| `85` | `verification_no_decline` |
| `90` | `cutoff_in_progress` |
| `91` | `issuer_or_switch_inoperative` |
| `92` | `routing_destination_not_found` |
| `93` | `legal_violation` |
| `94` | `duplicate_transmission` |
| `95` | `reconcile_error` |
| `96` | `system_malfunction` |
| `97` | `transaction_timeout` |
| `9G` | `blocked_by_cardholder` |
| `000` | `approved` |
| `001` | `honour_with_identification` |
| `002` | `partial_approval` |
| `100` | `declined` |
| `101` | `expired_card` |
| `106` | `pin_tries_exceeded` |
| `109` | `invalid_merchant` |
| `110` | `invalid_amount` |
| `111` | `invalid_account_number` |
| `115` | `function_not_supported` |
| `117` | `invalid_pin` |
| `119` | `transaction_not_permitted_cardholder` |
| `122` | `invalid_cvv` |
| `125` | `invalid_from_date` |
| `130` | `identification_required` |
| `181` | `format_error` |
| `183` | `unsupported_currency` |
| `187` | `card_replaced` |
| `189` | `account_closed` |
| `200` | `pickup_card` |
| `911` | `transaction_timeout` |
| `912` | `bank_unavailable` |

## Evidence and downstream use

- **Genuine TEST observations (PF-04).** The same-reference Verify reads on the declined-card and insufficient-funds fixtures returned HTTP 200, API success, and transaction status `failed`. Processor codes were `05` and `51`, respectively. Each approved synthetic case used one Initialize and one Verify, with no webhook receipt and no financial or entitlement effects during the observed window. The exact executed source and evidence hashes are in the [WELL-224 receipt](https://app.plane.so/symphony-development/browse/WELL-224#comment-4a4a97a9-5ccc-4410-8aef-47c082e10634). These observations do not establish the permanent status of either checkout capability or a general webhook delivery rule.
- **Conditional SA TEST scenarios (PF-04).** The token-not-generated fixture reached the PIN prompt and showed the documented failure. Verify reported `failed` with the gateway and processor codes absent. The Demo Bank 3DS failure control was reachable. After one cancellation, checkout continued waiting for the issuer and Verify reported `ongoing`. The cancellation outcome remains inconclusive. Both runs retained their original claims and Verify schedules with zero payment or entitlement effects. [Exact-source conditional observations](https://app.plane.so/symphony-development/browse/WELL-224#comment-d3788682-2bd7-42ca-b5d1-ac70b165f348).
- **Controlled proof (PF-01, PF-02, PF-03, PF-05).** The classifier tests exercise every documented card mapping, both approval codes, unsupported shapes and conflicting evidence. The isolated DEV proof checks Initialize error retention and repeat admission, PostgreSQL rollback guards, a failed Verify followed by success on the same reference, and replay after settlement. Existing WELL-191 proof continues to cover independent connections, two restarts, cooldown persistence and recovery when a worker is discarded or its database pool is interrupted.
- **Retention (PF-03).** Verify and signed webhook diagnostics use the existing immutable receipt and its source-scoped digest identity. Initialize diagnostics attach to the exact committed dispatch claim and can be recorded once. If the write fails, Commerce emits `persistence_failed` on the Initialize diagnostic event. The committed claim and Verify schedule still govern recovery. Typed allowlists reject unrestricted values, PostgreSQL bounds the representation to the scoped TEST integration, and historical rows remain null. Rollback refuses to erase stored diagnostics. Raw bodies, text, headers, customer information and credentials are outside the diagnostic value.
- **WELL-198 (PF-06).** S2-10, S2-13 and S2-15 can consume the payer-authorized `Commerce.paystack_test_payment_status/2` contract when its separately approved scope permits. Each committed Verify reservation resets the dispatch's display reason to `awaiting_payment_evidence`. Only that reservation can publish a more specific reason after Commerce classifies the receipt. Re-observing identical bytes can refresh the reason while preserving the receipt's original identity, timestamp and diagnostic. A later inconclusive read, interrupted write or unproven historical reason leaves the generic status. Rolling back the display column preserves the claims and receipts. Only a Commerce payment makes the result `verified`. An unresolved result permits only `await_reconciliation` and cannot authorize another charge or a replacement. Commerce telemetry counts observations, including repeated reads. Distinct obligations require grouping durable observations by the original claim.
- **Boundaries (PF-07).** These observations cover South African TEST hosted card payments. The historical abandonment receipt and controlled classifier proof establish the observed status and its application handling. The wider checkout-cancellation path and unanswered Demo Bank outcome remain open in the existing provider qualification work. Refunds, disputes, alternative channels, provider finality and production activation require their existing separate evidence.
