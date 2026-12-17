defmodule NewYou.Lab.Fp003Vs04T02.SubmissionWitness do
  @moduledoc false

  # Pure, in-memory transition witness. This module is never compiled into the app.
  defstruct [:pin, :answers, :frozen, :output, revision: 0, phase: :draft]

  def new(pin, answers), do: %__MODULE__{pin: pin, answers: answers}

  def edit(%__MODULE__{phase: :draft, revision: n} = state, n, answers) do
    {:ok, %{state | answers: answers, revision: n + 1}}
  end

  def edit(%__MODULE__{}, _, _), do: {:error, :not_editable}

  def submit(%__MODULE__{phase: :accepted, frozen: same} = state, same),
    do: {:ok, state}

  def submit(%__MODULE__{phase: :accepted}, _), do: {:error, :submission_exists}
  def submit(%__MODULE__{phase: :refund_reserved}, _), do: {:error, :refund_reserved}

  def submit(
        %__MODULE__{phase: :draft, pin: pin, revision: n, answers: answers} = state,
        %{operation: :example_submit, pin: pin, revision: n, answers: answers} = request
      )
      when map_size(request) == 4 do
    if fixture_pin?(pin) and complete?(answers) do
      {:ok, %{state | phase: :accepted, frozen: request}}
    else
      {:error, :cannot_freeze}
    end
  end

  def submit(%__MODULE__{phase: :draft}, _), do: {:error, :cannot_freeze}

  def reserve_ordinary_refund(%__MODULE__{phase: :accepted}), do: {:error, :already_accepted}
  def reserve_ordinary_refund(%__MODULE__{phase: :refund_reserved} = state), do: {:ok, state}

  def reserve_ordinary_refund(%__MODULE__{phase: :draft} = state),
    do: {:ok, %{state | phase: :refund_reserved}}

  def prepare(%__MODULE__{phase: :accepted, output: output} = state, _stub)
      when not is_nil(output),
      do: {:ready, state}

  def prepare(%__MODULE__{phase: :accepted, frozen: frozen} = state, stub)
      when is_function(stub, 1) do
    case stub.(frozen) do
      {:ok, %{result: :example_result, report: %{heading: :sample_title, body: :sample_body}}} ->
        output = %{result: :example_result, report: %{heading: :sample_title, body: :sample_body}}
        {:ready, %{state | output: output}}

      _fixture_pending ->
        {:pending, state}
    end
  end

  def prepare(%__MODULE__{}, _), do: {:error, :not_accepted}

  def status(%__MODULE__{phase: :accepted, output: nil}), do: :pending
  def status(%__MODULE__{phase: :accepted}), do: :fixture_report_ready
  def status(%__MODULE__{phase: phase}), do: phase

  defp fixture_pin?(%{version: "fictional-pack-v1", locale: locale} = pin),
    do: map_size(pin) == 2 and locale in [:en, :af]

  defp fixture_pin?(_), do: false

  defp complete?(%{tile: tile, connector: connector} = answers) do
    map_size(answers) == 2 and tile in [:square, :circle] and connector in [:curve, :line]
  end

  defp complete?(_), do: false
end
