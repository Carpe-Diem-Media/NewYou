# Paystack TEST Commerce runner

Use `NewYou.Commerce.PaystackCampaign` in a private IEx session on the approved,
campaign-bound DEV allocation. Keep the receiver off for the scheduled recovery
observation. Each stage retains the application's existing approval checks.
Checkout capabilities, credentials, and provider references belong in the private
execution record.

1. Call `register/0` once. Retain the payer identity and credentials privately.
2. After the existing Plan approval is bound to that payer, call `prepare/1`.
   Retain the accepted purchase and attempt IDs.
3. Apply the existing attempt-scoped Initialize approval. Call
   `initialize_primary/2` with the credentials and accepted purchase ID.
   Pause for the authorized hosted checkout completion.
4. Call `qualify_primary/2` after the primary Verify is due. It requires the
   owning Commerce status to confirm payment and the purchased Plan right to be
   present before it returns the secondary binding.
5. With the separately scoped operation approval, call `initialize_secondary/2`
   with the binding and approved Initialize operation IDs. Pause for the
   authorized secondary hosted checkout completion.
6. Call `qualify_secondary/2` with the binding and approved Verify operation
   IDs. It resolves the payment through the owning receipt and reserves the
   excess refund intent. If Verify committed before reservation, use
   `reserve_secondary/2` with the same binding and Verify operation IDs.
7. Apply the existing Create and automatic-read approvals to the returned
   intent ID and request digest. Call `dispatch/2` once. Preserve the original
   intent and approvals if the result is uncertain.
8. Call `reconcile/2` with the same intent ID and digest once the round is due
   and the transport ledger records Create completion. This runs one targeted
   AshOban worker inline. Success returns the verified durable round and count
   of reserved transport exchanges. A reserved exchange records budget use.
   Use the separate outcome stage to verify settlement.
9. Call `outcome/2` with the credentials and intent ID. A processed excess
   obligation with a held Plan right is the expected outcome. An owed
   obligation remains open for source-specific recovery within its approved
   limits.

The inline worker builds the job from the durable intent. A missing or exhausted
queue job cannot erase that obligation. The refund worker takes the existing
durable reservation, then uses the existing request and round limits.
