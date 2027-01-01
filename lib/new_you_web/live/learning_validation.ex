defmodule NewYouWeb.LearningValidation do
  @moduledoc """
  Associates the synthetic learning workspace's current error with its originating
  form and affected controls without changing domain validation or focus.
  """

  @alert_id "learning-error"

  @type context :: %{
          event: String.t(),
          target: term(),
          fields: [String.t()],
          invalid: [String.t()]
        }
  @type attrs :: %{optional(String.t()) => String.t() | nil}

  @doc "Returns transient form context; only event and target identifiers, not editable values."
  @spec context(String.t(), map()) :: context()
  def context(event, params) do
    target =
      case event do
        event when event in ~w(manage-enrol manage-pause manage-resume manage-reuse) ->
          params["edition"]

        event when event in ~w(manage-suspend manage-restore) ->
          {params["edition"], params["person"]}

        "manage-feedback" ->
          {params["attempt"], params["block"]}

        _ ->
          nil
      end

    %{event: event, target: target, fields: [], invalid: []}
  end

  @doc "Associates controls; only individually identified failures are marked invalid."
  @spec link(context(), [String.t()], [String.t()]) :: context()
  def link(context, fields, invalid \\ []) do
    %{context | fields: fields, invalid: invalid}
  end

  @doc "Maps the Editor's existing validation reason to its exact control or control group."
  @spec studio(context(), atom()) :: context()
  def studio(context, reason) do
    case reason do
      :title -> link(context, ["title"], ["title"])
      :day -> link(context, ["day"], ["day"])
      :content -> link(context, ["body"], ["body"])
      :course -> link(context, ~w(duration cover))
      :form -> link(context, ~w(body options))
      :choice -> link(context, ~w(body options))
      :quiz -> link(context, ~w(body options answer feedback))
      :media -> link(context, ~w(body url))
      _ -> context
    end
  end

  @doc """
  Uses Management's original domain error, before localization, to associate
  the affected form or field group. Combined validation does not imply every
  individual field is invalid.
  """
  @spec management(context(), String.t()) :: context()
  def management(%{event: event} = context, reason) do
    case {event, reason} do
      {"manage-add", "That learner is already on the list."} ->
        link(context, ["email"], ["email"])

      {"manage-add", "Enter a fictional name and an address ending in @example.test."} ->
        link(context, ~w(name email))

      {"manage-preview", "Enter a fictional name and an address ending in @example.test."} ->
        link(context, ["rows"], ["rows"])

      {"manage-create",
       "Check the draft, edition name, start date and access days. Select at least one learner."} ->
        link(context, ~w(name start access_days members))

      {"manage-feedback", "Choose a submitted image and enter feedback."} ->
        link(context, ["feedback"])

      {"manage-enrol", "Check the selected item and try again."} ->
        link(context, ["members"])

      _ ->
        context
    end
  end

  @doc "Links the error summary to the originating form, including non-field recovery errors."
  @spec form_attrs(String.t() | nil, context() | nil, String.t() | [String.t()], term()) ::
          attrs()
  def form_attrs(error, context, events, target \\ nil) do
    if relevant?(error, context, events, target) do
      %{
        "aria-describedby" => @alert_id,
        "aria-invalid" => if(context.fields != [], do: "true")
      }
    else
      %{}
    end
  end

  @doc "Links the shared alert to an implicated control, never an unrelated sibling or form."
  @spec field_attrs(
          String.t() | nil,
          context() | nil,
          String.t() | [String.t()],
          String.t(),
          term()
        ) ::
          attrs()
  def field_attrs(error, context, events, field, target \\ nil) do
    if relevant?(error, context, events, target) and field in context.fields do
      %{
        "aria-describedby" => @alert_id,
        "aria-invalid" => if(field in context.invalid, do: "true")
      }
    else
      %{}
    end
  end

  defp relevant?(error, %{event: event, target: target}, events, target),
    do: not is_nil(error) and event in List.wrap(events)

  defp relevant?(_, _, _, _), do: false
end
