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
        id={"case-" <> @intent}
        action="/dev/operator/commercial-case"
        method="post"
        autocomplete="off"
        class="grid min-w-0 gap-design-sm"
      >
        <input type="hidden" name="intent" value={@intent} />
        <input type="hidden" name="state" value={@state} />
        {render_slot(@inner_block)}
        <.field id={"case-" <> @intent <> "-grant"} name="grant_id" label={@grant_label} />
        <div>
          <.primary_button :if={@primary} type="submit" adaptive>{@label}</.primary_button>
          <.secondary_button :if={!@primary} type="submit">{@label}</.secondary_button>
        </div>
      </.form>
      """
    end

    @doc false
    def money(amount, currency) when is_integer(amount),
      do: "#{currency} #{div(amount, 100)}.#{String.pad_leading("#{rem(amount, 100)}", 2, "0")}"

    def money(_, _), do: "Not recorded"

    @doc false
    def label(:plan), do: "Plan"
    def label(:assessment), do: "Assessment"
    def label(:bundle), do: "Plan and Assessment bundle"
    def label(:verified), do: "Payment verified"
    def label(:pending), do: "Payment pending"
    def label(:accepted), do: "Accepted, unpaid"
    def label(:none), do: "No correction"
    def label(:owed), do: "Refund owed"
    def label(:processed), do: "Refund settled"
    def label(:unresolved), do: "Unresolved"
    def label(:held_unconsumed), do: "Held, not used"
    def label(:available_unused), do: "Available, not used"
    def label(:ended), do: "Ended"
    def label(:proposed), do: "Proposed, awaiting independent review"

    def label(:approved),
      do:
        "Approved, not yet applied. Approval lapses within 24 hours, or sooner if the reviewer's authority ends"

    def label(:rejected), do: "Rejected"
    def label(:withdrawn), do: "Withdrawn"
    def label(:expired), do: "Approval expired"
    def label(:invalidated), do: "Invalidated"
    def label(:applied), do: "Applied"
    def label(:contested), do: "Disputed"
    def label(:automatic_reads_exhausted), do: "Automatic refund reads exhausted"

    def label(value) when is_atom(value),
      do: value |> Atom.to_string() |> String.replace("_", " ")

    @doc false
    def result(:committed, "propose"),
      do: "Proposal recorded. No money or right changes until an independent approval is applied."

    def result(:committed, "approve"),
      do: "Approval recorded. Nothing changes until a separate authorised apply."

    def result(:committed, "apply"),
      do: "Correction applied. The refund stays owed until settlement is confirmed."

    def result(:committed, "close"), do: "Case closed."
    def result(:committed, _), do: "Action recorded."

    def result(:refused, _),
      do: "Action not completed. The committed status of this case is shown below."

    @doc false
    def actions(nil), do: [:propose]
    def actions(%{closed_at: %DateTime{}}), do: [:propose]
    def actions(%{state: :proposed}), do: [:review, :withdraw]
    def actions(%{state: :approved}), do: [:apply, :withdraw]
    def actions(%{state: :applied}), do: [:finish]
    def actions(_), do: [:propose]
  end
end
