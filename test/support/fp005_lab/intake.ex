defmodule FP005Lab.Intake do
  @moduledoc """
  Participant fixture choices select existing FP-004 test vectors. No answer
  or field here defines clinical routing, thresholds or eligibility.
  """
  alias FP005Lab.{Demo, FoodSource}
  alias NewYou.FP004Lab
  alias NewYou.FP004Lab.Protocol

  @cases %{"a" => :a, "b" => :b, "c" => :c, "d" => :d}
  @routes %{
    eligible_automated: :ready,
    general_wellness_only: :wellness,
    professional_review_required: :professional_review,
    insufficient_information: :incomplete
  }

  def submit(s, ctx, %{"choice" => choice} = params) when is_map_key(@cases, choice) do
    stage = Map.get(params, "stage", "submit")
    meals = Map.get(params, "meals", "3")
    excluded = Map.get(params, "exclude", "")
    draft = %{choice: choice, meals: meals, excluded: excluded}

    with true <-
           stage in ["save", "submit"] and meals in ["3", "4"] and
             excluded in ["", "oats", "yogurt", "both"],
         true <- stage == "save" or revised_inputs_allowed?(s, draft),
         {:ok, event} <- save_answer(ctx, s.answer, choice),
         {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health) do
      saved = %{s | draft: draft, answer: event.id, basis: digest(basis), status: :intake}
      if stage == "save", do: {:ok, saved}, else: evaluate(saved, ctx)
    else
      _ -> {:error, :denied}
    end
  end

  def submit(_, _, _), do: {:error, :denied}

  defp revised_inputs_allowed?(s, draft) do
    not Enum.any?(s.superseded, fn previous ->
      (previous.status in [:delayed, :unfulfillable] or Map.get(previous, :failures, 0) > 0) and
        previous.meals == String.to_integer(draft.meals) and
        previous.excluded == exclusions(draft.excluded)
    end)
  end

  defp save_answer(ctx, parent, choice) do
    value = if choice == "d", do: "unknown", else: "present"
    observation = Map.put(Demo.observation_input(value), :field, :meals)

    input =
      if parent,
        do: Map.merge(observation, %{kind: :correction, parent_id: parent}),
        else: observation

    FP004Lab.save_intake(ctx.subject, ctx.health, input)
  end

  defp evaluate(s, ctx) do
    kind = Map.fetch!(@cases, s.draft.choice)

    with {:ok, d} <-
           Protocol.reassess_fixture(
             {ctx.subject, ctx.health},
             {s.scope, s.owner, s.protocol_version},
             {s.review_intent, s.decision, kind},
             :keep
           ),
         status = Map.fetch!(@routes, d.outcome),
         {:ok, food_pins, food_approvals} <- food_basis(status) do
      request = if status == :ready, do: Ecto.UUID.generate()

      facts =
        if request,
          do: [%{kind: :request, id: request, request: request, day: Date.utc_today()} | s.facts],
          else: s.facts

      {:ok,
       %{
         Map.put(s, :food_approvals, food_approvals)
         | status: status,
           decision: d.id,
           review_intent: Ecto.UUID.generate(),
           meals: String.to_integer(s.draft.meals),
           excluded: exclusions(s.draft.excluded),
           generation: %{s.generation | failures: 0},
           request: request,
           food_pins: food_pins,
           facts: facts
       }}
    end
  end

  defp food_basis(:ready) do
    pins = FoodSource.pins()
    with {:ok, approvals} <- FoodSource.approval_pins(pins), do: {:ok, pins, approvals}
  end

  defp food_basis(_), do: {:ok, nil, nil}

  defp exclusions("both"), do: ["oats", "yogurt"]
  defp exclusions(""), do: []
  defp exclusions(value), do: [value]

  def return_intake(%{status: :professional_review} = s, ctx) do
    with true <- s.editorial.actors.safety == ctx.staff.safety,
         {:ok, basis} <- FP004Lab.fixture_basis(ctx.subject, ctx.health),
         true <- digest(basis) == s.basis,
         {:ok, %{outcome: :professional_review_required}} <-
           Protocol.current_locked(s.scope, s.owner, s.protocol_version, s.decision) do
      review = %{
        decision: s.decision,
        basis: s.basis,
        reviewer: ctx.staff.safety,
        action: :return_intake
      }

      {:ok, %{s | status: :intake, reviews: [review | s.reviews]}}
    else
      _ -> {:error, :denied}
    end
  end

  def return_intake(_, _), do: {:error, :denied}
  defp digest(value), do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
end
