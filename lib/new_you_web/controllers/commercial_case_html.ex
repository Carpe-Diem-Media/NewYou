if Mix.env() == :test do
  defmodule NewYouWeb.CommercialCaseHTML do
    @moduledoc false
    use NewYouWeb, :html

    import NewYouWeb.SignInComponents, only: [auth_shell: 1]
    import NewYouWeb.Components.Design.Button, only: [primary_button: 1, secondary_button: 1]

    embed_templates "commercial_case_html/*"

    attr :id, :string, required: true
    attr :name, :string, required: true
    attr :label, :string, required: true
    attr :type, :string, default: "text"
    attr :maximum, :integer, default: 36
    attr :autocomplete, :string, default: "off"

    defp field(assigns) do
      ~H"""
      <div class="grid min-w-0 gap-design-xs">
        <label for={@id} class="text-design-body-sm font-design-bold">{@label}</label>
        <input
          id={@id}
          name={@name}
          type={@type}
          maxlength={@maximum}
          autocomplete={@autocomplete}
          inputmode={if @name == "code", do: "numeric"}
          pattern={if @name == "code", do: "[0-9]{6}"}
          spellcheck="false"
          required
          class="h-design-input-height w-full min-w-0 rounded-design-sm border border-design-ink-muted bg-design-surface px-design-base py-design-sm text-design-body-sm text-design-ink focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-design-primary"
        />
      </div>
      """
    end

    attr :id, :string, required: true
    attr :path, :string, required: true
    attr :state, :string, required: true
    attr :intent, :string, required: true
    attr :label, :string, required: true
    attr :grant_label, :string, required: true
    attr :primary, :boolean, default: false
    slot :inner_block

    defp action_form(assigns) do
      ~H"""
      <.form
        for={%{}}
        id={@id}
        action={@path}
        method="post"
        autocomplete="off"
        class="grid min-w-0 gap-design-sm"
      >
        <input type="hidden" name="intent" value={@intent} />
        <input type="hidden" name="state" value={@state} />
        {render_slot(@inner_block)}
        <.field id={@id <> "-grant"} name="grant_id" label={@grant_label} />
        <div>
          <.primary_button :if={@primary} type="submit" adaptive>{@label}</.primary_button>
          <.secondary_button :if={!@primary} type="submit">{@label}</.secondary_button>
        </div>
      </.form>
      """
    end

    # Ordinary internal operator labels. None of this is governed participant
    # copy; Afrikaans follows the shared copy glossary where a term exists.
    @text %{
      title: {"Commercial case", "Kommersiële saak"},
      intro:
        {"View one accepted case at a time under your current Finance or Support grant.",
         "Bekyk een aanvaarde saak op 'n slag onder jou huidige Finansies- of Ondersteuningstoekenning."},
      unavailable:
        {"Case unavailable. Open the case again to check its current status.",
         "Saak nie beskikbaar nie. Maak die saak weer oop om die huidige status na te gaan."},
      finance_view: {"Finance view", "Finansiesiening"},
      support_view: {"Support view", "Ondersteuningsiening"},
      read_only: {"This case is read-only.", "Hierdie saak is slegs-lees."},
      provider_read_only:
        {"Provider-backed case. This view is read-only.",
         "Saak met betalingsbewys van 'n verskaffer. Hierdie aansig is slegs-lees."},
      case_reference: {"Case reference", "Saakverwysing"},
      product: {"Product", "Produk"},
      payment: {"Payment", "Betaling"},
      correction: {"Correction", "Regstelling"},
      dispute: {"Primary payment dispute", "Dispuut oor primêre betaling"},
      additional_dispute:
        {"Verified additional collection dispute",
         "Dispuut oor geverifieerde bykomende invordering"},
      refund_recovery: {"Refund recovery", "Terugbetalingsherstel"},
      components_rights: {"Components and rights", "Komponente en regte"},
      component: {"Component", "Komponent"},
      accepted_allocation: {"Accepted allocation", "Aanvaarde toewysing"},
      right: {"Effective access", "Effektiewe toegang"},
      stored_right: {"Stored entitlement state", "Gestoorde regtoestand"},
      money: {"Money", "Geld"},
      accepted_total: {"Accepted total", "Aanvaarde totaal"},
      terms_reference: {"Accepted disclosure reference", "Aanvaarde openbaarmakingsverwysing"},
      product_delivery: {"Product delivery", "Produklewering"},
      price_version: {"Accepted price version", "Aanvaarde prysweergawe"},
      accepted_at: {"Order accepted (UTC)", "Bestelling aanvaar (UTC)"},
      verified_at: {"Payment verified (UTC)", "Betaling geverifieer (UTC)"},
      recorded_at: {"Dispute recorded (UTC)", "Dispuut aangeteken (UTC)"},
      dispute_match:
        {"Compare SHA-256 of dispute ID:transaction ID:reference",
         "Vergelyk SHA-256 van dispuut-ID:transaksie-ID:verwysing"},
      unmatched: {"Dispute match unresolved", "Dispuutpassing onopgelos"},
      delivery: {"Plan delivery unverified", "Planlewering ongeverifieer"},
      allocation_version: {"Allocation version", "Toewysingsweergawe"},
      outstanding_refund: {"Outstanding refund", "Uitstaande terugbetaling"},
      primary_collection: {"Qualified primary collection", "Gekwalifiseerde primêre invordering"},
      primary_refund: {"Primary refund obligation", "Primêre terugbetalingsverpligting"},
      primary_refund_evidence:
        {"Primary refund evidence status", "Status van primêre terugbetalingsbewys"},
      primary_refund_evidence_integrity:
        {"Primary refund evidence consistency", "Konsekwentheid van primêre terugbetalingsbewys"},
      primary_refund_status: {"Primary refund status", "Status van primêre terugbetaling"},
      primary_refund_reconciliation:
        {"Primary refund reconciliation status", "Status van primêre terugbetalingsversoening"},
      additional_collection: {"Additional collection evidence", "Bykomende invorderingsbewys"},
      additional_refund: {"Additional refund obligation", "Bykomende terugbetalingsverpligting"},
      additional_refund_evidence:
        {"Additional refund evidence status", "Status van bykomende terugbetalingsbewys"},
      additional_refund_evidence_integrity:
        {"Additional refund evidence consistency",
         "Konsekwentheid van bykomende terugbetalingsbewys"},
      entitlement_consequence:
        {"Initial entitlement consequence acknowledgement",
         "Erkenning van aanvanklike regte-gevolg"},
      dispute_effect:
        {"Primary dispute effect delivery acknowledgement",
         "Erkenning van primêre dispuut-effeklewering"},
      additional_dispute_effect:
        {"Additional dispute effect delivery acknowledgement",
         "Erkenning van bykomende dispuut-effeklewering"},
      qualified_effect:
        {"Primary qualified dispute access effect",
         "Gekwalifiseerde toegangs-effek van primêre dispuut"},
      additional_collection_evidence:
        {"Additional collection evidence status", "Status van bykomende invorderingsbewys"},
      decisions: {"Correction decisions", "Regstellingsbesluite"},
      open_decisions: {"Open corrections", "Oop regstellings"},
      older_open: {"Show older open corrections", "Wys ouer oop regstellings"},
      older_page:
        {"Showing older open corrections. Refresh status to return to the newest.",
         "Ouer oop regstellings word gewys. Verfris status om na die nuutste terug te keer."},
      no_decisions: {"No correction has been proposed.", "Geen regstelling is voorgestel nie."},
      decision: {"Correction", "Regstelling"},
      status: {"Status", "Status"},
      amount: {"Amount", "Bedrag"},
      approval_expires: {"Approval expires", "Goedkeuring verval"},
      committed_here:
        {"Your last action on this correction was recorded.",
         "Jou laaste aksie op hierdie regstelling is aangeteken."},
      refused_here:
        {"Your last action on this correction was not completed.",
         "Jou laaste aksie op hierdie regstelling is nie voltooi nie."},
      reference: {"Reference", "Verwysing"},
      refund: {"Refund", "Terugbetaling"},
      consequence: {"Entitlement consequence", "Regte-gevolg"},
      closure: {"Closure", "Afsluiting"},
      closed: {"Closed", "Gesluit"},
      not_closed: {"Not closed", "Nie gesluit nie"},
      recover: {"Check this same proposal", "Gaan hierdie selfde voorstel na"},
      propose_heading: {"Propose a correction", "Stel 'n regstelling voor"},
      propose: {"Propose correction", "Stel regstelling voor"},
      unused_component: {"Unused component", "Ongebruikte komponent"},
      proposal_grant: {"Your proposal grant ID", "Jou voorstel-toekennings-ID"},
      approval_grant: {"Your approval grant ID", "Jou goedkeuring-toekennings-ID"},
      apply_grant: {"Your apply grant ID", "Jou toepassing-toekennings-ID"},
      reconcile_grant: {"Your reconcile grant ID", "Jou rekonsiliasie-toekennings-ID"},
      close_grant: {"Your close grant ID", "Jou sluiting-toekennings-ID"},
      approve: {"Approve proposal", "Keur voorstel goed"},
      reject: {"Reject proposal", "Wys voorstel af"},
      withdraw: {"Withdraw proposal", "Trek voorstel terug"},
      apply: {"Apply approved correction", "Pas goedgekeurde regstelling toe"},
      reconcile: {"Reconcile refund status", "Rekonsilieer terugbetalingstatus"},
      close: {"Close correction", "Sluit regstelling"},
      refresh: {"Refresh status", "Verfris status"},
      view: {"View", "Siening"},
      finance: {"Finance", "Finansies"},
      support: {"Support", "Ondersteuning"},
      inspection_grant: {"Your inspection grant ID", "Jou insae-toekennings-ID"},
      password: {"Your password", "Jou wagwoord"},
      code: {"Your authenticator code", "Jou verifieerderkode"},
      open: {"Open case", "Maak saak oop"},
      language: {"Language", "Taal"},
      english: {"English", "Engels"},
      afrikaans: {"Afrikaans", "Afrikaans"},
      not_recorded: {"Not recorded", "Nie aangeteken nie"},
      acknowledged:
        {"Case details are not available to you now. Open the case again with a current inspection grant.",
         "Saakbesonderhede is nie nou vir jou beskikbaar nie. Maak die saak weer oop met 'n huidige insae-toekenning."},
      uncertain:
        {"Outcome not confirmed. Do not repeat the action. Refresh to see the committed status before doing anything else.",
         "Uitkoms nie bevestig nie. Moenie die aksie herhaal nie. Verfris om die vasgelegde status te sien voordat jy enigiets anders doen."},
      uncertain_proposal:
        {"Outcome not confirmed. Do not start a new proposal. Submitting this same proposal again returns the one already recorded or records it once.",
         "Uitkoms nie bevestig nie. Moenie 'n nuwe voorstel begin nie. Om hierdie selfde voorstel weer in te dien, gee die een wat reeds aangeteken is terug of teken dit een keer aan."}
    }

    @doc false
    def t(key, locale), do: pick(Map.fetch!(@text, key), locale)

    defp pick({en, _af}, "en"), do: en
    defp pick({_en, af}, "af"), do: af

    @doc false
    def money(amount, currency, locale) when is_integer(amount) do
      separator = if locale == "af", do: ",", else: "."
      fraction = amount |> rem(100) |> Integer.to_string() |> String.pad_leading(2, "0")
      "#{currency} #{div(amount, 100)}#{separator}#{fraction}"
    end

    def money(_, _, locale), do: t(:not_recorded, locale)

    @labels %{
      plan: {"Plan", "Plan"},
      assessment: {"Assessment", "Assessering"},
      bundle: {"Plan and Assessment bundle", "Plan-en-Assessering-bundel"},
      verified: {"Payment verified", "Betaling geverifieer"},
      pending: {"Payment pending", "Betaling hangende"},
      accepted: {"Accepted, unpaid", "Aanvaar, onbetaal"},
      none: {"No correction", "Geen regstelling"},
      owed: {"Refund owed", "Terugbetaling verskuldig"},
      processed: {"Refund settled", "Terugbetaling vereffen"},
      unresolved: {"Unresolved", "Onopgelos"},
      held_unconsumed: {"Held, not used", "Gehou, nie gebruik nie"},
      available_unused: {"Available, not used", "Beskikbaar, nie gebruik nie"},
      ended: {"Ended", "Beëindig"},
      suspended: {"Suspended", "Opgeskort"},
      consumed: {"Used", "Gebruik"},
      closed: {"Closed", "Gesluit"},
      excess: {"Excess payment", "Oorbetaling"},
      unallocated: {"Unallocated", "Ontoegewys"},
      unavailable: {"Unavailable", "Nie beskikbaar nie"},
      pending_acknowledgement: {"Pending owner acknowledgement", "Wag op eienaarerkenning"},
      acknowledged: {"Acknowledged by owner", "Deur eienaar erken"},
      pending_effect_acknowledgement: {"Pending effect acknowledgement", "Wag op effekerkenning"},
      effect_acknowledged: {"Effect acknowledged", "Effek erken"},
      pending_entitlement_consequence_acknowledgement:
        {"Pending entitlement consequence acknowledgement", "Wag op erkenning van regte-gevolg"},
      entitlement_consequence_acknowledged:
        {"Entitlement consequence acknowledged", "Regte-gevolg erken"},
      conflicting:
        {"Conflicting provider refund evidence", "Botsende verskaffer-terugbetalingsbewys"},
      inconclusive:
        {"Provider refund evidence inconclusive", "Verskaffer-terugbetalingsbewys is onbeslis"},
      none_recorded:
        {"No additional collection recorded", "Geen bykomende invordering is aangeteken nie"},
      verified_refund_unresolved:
        {"Additional collection verified; refund unresolved",
         "Bykomende invordering is geverifieer; terugbetaling is onopgelos"},
      available: {"Available", "Beskikbaar"},
      withhold: {"Withheld", "Weerhou"},
      suspend: {"Suspension", "Opskorting"},
      restore: {"Restoration", "Herstel"},
      end: {"End access", "Beëindig toegang"},
      proposed:
        {"Proposed, awaiting independent review", "Voorgestel, wag op onafhanklike hersiening"},
      approved:
        {"Approved, not yet applied. Approval lapses within 24 hours, or sooner if the reviewer's authority ends",
         "Goedgekeur, nog nie toegepas nie. Goedkeuring verval binne 24 uur, of gouer as die hersiener se magtiging eindig"},
      rejected: {"Rejected", "Afgewys"},
      withdrawn: {"Withdrawn", "Teruggetrek"},
      expired: {"Approval expired", "Goedkeuring verval"},
      invalidated: {"Invalidated", "Ongeldig verklaar"},
      applied: {"Applied", "Toegepas"},
      contested: {"Disputed", "Betwis"},
      awaiting_feedback: {"Dispute awaiting feedback", "Dispuut wag op terugvoer"},
      under_review: {"Dispute under review", "Dispuut word hersien"},
      restored: {"Dispute resolved, payment kept", "Dispuut opgelos, betaling behou"},
      lost: {"Dispute lost", "Dispuut verloor"},
      automatic_reads_exhausted:
        {"Automatic refund reads exhausted", "Outomatiese terugbetalingslesings uitgeput"}
    }

    @doc false
    def label(value, locale) when is_map_key(@labels, value), do: pick(@labels[value], locale)
    def label(_value, locale), do: label(:unavailable, locale)

    @doc false
    def result({:committed, "propose", %{state: :proposed}}, "en"),
      do: "Proposal recorded. No money or right changes until an independent approval is applied."

    def result({:committed, "propose", %{state: :proposed}}, "af"),
      do:
        "Voorstel aangeteken. Geen geld of reg verander voordat 'n onafhanklike goedkeuring toegepas is nie."

    # A replayed submission returns the decision it already recorded, in its
    # current committed state. No new proposal was made.
    def result({:committed, "propose", %{state: _} = answer}, "en"),
      do:
        "This proposal was already recorded and no new proposal was made. Its status: #{decision_status(answer, "en")}."

    def result({:committed, "propose", %{state: _} = answer}, "af"),
      do:
        "Hierdie voorstel is reeds aangeteken en geen nuwe voorstel is gemaak nie. Sy status: #{decision_status(answer, "af")}."

    def result({:committed, "approve", _}, "en"),
      do: "Approval recorded. Nothing changes until a separate authorised apply."

    def result({:committed, "approve", _}, "af"),
      do: "Goedkeuring aangeteken. Niks verander voor 'n aparte gemagtigde toepassing nie."

    def result({:committed, "apply", _}, "en"),
      do: "Correction applied. The refund stays owed until settlement is confirmed."

    def result({:committed, "apply", _}, "af"),
      do: "Regstelling toegepas. Die terugbetaling bly verskuldig totdat vereffening bevestig is."

    def result({:committed, "reject", _}, "en"), do: "Proposal rejected."
    def result({:committed, "reject", _}, "af"), do: "Voorstel afgewys."
    def result({:committed, "withdraw", _}, "en"), do: "Proposal withdrawn."
    def result({:committed, "withdraw", _}, "af"), do: "Voorstel teruggetrek."
    # Reconcile only requests a fresh settlement check unless the owner
    # already held the refund as settled.
    def result({:committed, "reconcile", %{refund_state: :processed}}, "en"),
      do: "Refund settlement is confirmed."

    def result({:committed, "reconcile", %{refund_state: :processed}}, "af"),
      do: "Terugbetalingsvereffening is bevestig."

    def result({:committed, "reconcile", _}, "en"),
      do:
        "Reconciliation requested. Refund settlement is not confirmed yet. Refresh later to check."

    def result({:committed, "reconcile", _}, "af"),
      do:
        "Rekonsiliasie aangevra. Terugbetalingsvereffening is nog nie bevestig nie. Verfris later om na te gaan."

    def result({:committed, "close", _}, "en"),
      do: "This correction is closed. Other open corrections on the case are listed below."

    def result({:committed, "close", _}, "af"),
      do:
        "Hierdie regstelling is gesluit. Ander oop regstellings op die saak word hieronder gelys."

    def result({:refused, _, _}, "en"),
      do: "Action not completed. The committed status of this case is shown below."

    def result({:refused, _, _}, "af"),
      do: "Aksie nie voltooi nie. Die vasgelegde status van hierdie saak word hieronder gewys."

    def result({:uncertain, _, _}, locale), do: t(:uncertain, locale)

    @acknowledgements %{
      "propose" => {"Proposal recorded.", "Voorstel aangeteken."},
      "approve" => {"Approval recorded.", "Goedkeuring aangeteken."},
      "apply" => {"Correction applied.", "Regstelling toegepas."},
      "reject" => {"Proposal rejected.", "Voorstel afgewys."},
      "withdraw" => {"Proposal withdrawn.", "Voorstel teruggetrek."},
      "reconcile" => {"Reconciliation request recorded.", "Rekonsiliasieversoek aangeteken."},
      "close" => {"Correction closed.", "Regstelling gesluit."}
    }

    # The case-free page names only the operator's own action and its owner
    # answer. It states no case fact and points to nothing below it.
    @doc false
    def acknowledgement({:committed, action, _}, locale)
        when is_map_key(@acknowledgements, action),
        do: pick(@acknowledgements[action], locale)

    def acknowledgement({:refused, _, _}, "en"), do: "Action not completed."
    def acknowledgement({:refused, _, _}, "af"), do: "Aksie nie voltooi nie."
    def acknowledgement(result, locale), do: result(result, locale)

    # How a listed decision relates to the operator's last action: its answer
    # was recorded, it was refused, or it is only kept in view.
    @doc false
    def selection({:committed, _, %{id: id}}, %{id: id}), do: :committed_here
    def selection({:refused, _, id}, %{id: id}) when is_binary(id), do: :refused_here
    def selection(_, _), do: nil

    defp decision_status(%{closed_at: %DateTime{}}, locale), do: t(:closed, locale)
    defp decision_status(%{state: state}, locale), do: label(state, locale)

    # A stable short reference: the random tail of the decision's UUIDv7.
    @doc false
    def reference(id) when is_binary(id), do: String.slice(id, -8, 8)

    @consequences %{
      acknowledged: {"Acknowledged", "Erken"},
      awaiting: {"Awaiting acknowledgement", "Wag op erkenning"},
      not_due:
        {"Not due until the refund settles",
         "Nie verskuldig voordat die terugbetaling vereffen nie"},
      not_required: {"Not required for an excess payment", "Nie nodig vir 'n oorbetaling nie"},
      unavailable: {"Unavailable", "Nie beskikbaar nie"}
    }

    @doc false
    def consequence(value, locale),
      do: pick(Map.get(@consequences, value, @consequences.unavailable), locale)

    @doc false
    def listed(%{open_decisions: total, listed_open_decisions: shown}, "en"),
      do: "#{shown} of #{total} listed, newest first."

    def listed(%{open_decisions: total, listed_open_decisions: shown}, "af"),
      do: "#{shown} van #{total} gelys, nuutste eerste."

    @doc false
    def actions(%{closed_at: %DateTime{}}), do: []
    def actions(%{state: :proposed}), do: [:review, :withdraw]
    def actions(%{state: :approved}), do: [:apply, :withdraw]
    def actions(%{state: :applied}), do: [:finish]
    def actions(_), do: []

    @doc false
    def other_locale("en"), do: "af"
    def other_locale("af"), do: "en"
  end
end
