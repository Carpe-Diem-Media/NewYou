defmodule NewYou.Commerce.PaystackResponse do
  @moduledoc """
  Bounded diagnostic vocabulary for Paystack TEST payment observations.

  The response layers are independent. Only Commerce can qualify evidence
  against an accepted purchase and apply a payment.
  """

  @catalogue %{
    "00" => "approved",
    "01" => "refer_to_card_issuer",
    "02" => "refer_to_card_issuer_special",
    "03" => "invalid_merchant",
    "04" => "pickup_card",
    "05" => "do_not_honor",
    "06" => "processing_error",
    "07" => "pickup_card_special",
    "08" => "honour_with_identification",
    "09" => "processing",
    "10" => "partial_approval",
    "11" => "vip_approval",
    "12" => "invalid_transaction",
    "13" => "invalid_amount",
    "14" => "invalid_account_number",
    "15" => "no_such_issuer",
    "16" => "approved_update_track_3",
    "17" => "customer_cancellation",
    "18" => "customer_dispute",
    "19" => "reenter_transaction",
    "20" => "invalid_response",
    "21" => "no_action_taken",
    "22" => "suspected_malfunction",
    "23" => "unacceptable_transaction_fee",
    "24" => "file_update_not_supported",
    "25" => "unable_to_locate_record",
    "26" => "duplicate_file_update",
    "27" => "file_update_field_edit_error",
    "28" => "file_temporarily_unavailable",
    "29" => "file_update_not_successful",
    "30" => "format_error",
    "31" => "bank_not_supported",
    "32" => "completed_partially",
    "33" => "expired_card",
    "34" => "suspected_fraud",
    "35" => "contact_acquirer",
    "36" => "restricted_card",
    "37" => "call_acquirer_security",
    "38" => "pin_tries_exceeded",
    "39" => "no_credit_account",
    "40" => "function_not_supported",
    "41" => "pickup_lost_card",
    "42" => "no_universal_account",
    "43" => "pickup_stolen_card",
    "44" => "no_investment_account",
    "45" => "account_closed",
    "46" => "identification_required",
    "47" => "identification_cross_check_required",
    "51" => "insufficient_funds",
    "52" => "no_checking_account",
    "53" => "no_savings_account",
    "54" => "expired_card",
    "55" => "invalid_pin",
    "56" => "no_card_record",
    "57" => "transaction_not_permitted_cardholder",
    "58" => "transaction_not_permitted_terminal",
    "59" => "suspected_fraud",
    "60" => "contact_acquirer",
    "61" => "daily_limit_exceeded",
    "62" => "restricted_card",
    "63" => "security_violation",
    "64" => "original_amount_incorrect",
    "65" => "withdrawal_frequency_exceeded",
    "66" => "call_acquirer_security",
    "67" => "hard_capture",
    "68" => "response_received_too_late",
    "69" => "advice_received_too_late",
    "75" => "pin_tries_exceeded",
    "76" => "unable_to_locate_previous_message",
    "77" => "previous_message_inconsistent",
    "78" => "card_blocked_first_use",
    "80" => "credit_issuer_unavailable",
    "81" => "pin_cryptographic_error",
    "82" => "cvv_verification_failed",
    "83" => "unable_to_verify_pin",
    "85" => "verification_no_decline",
    "90" => "cutoff_in_progress",
    "91" => "issuer_or_switch_inoperative",
    "92" => "routing_destination_not_found",
    "93" => "legal_violation",
    "94" => "duplicate_transmission",
    "95" => "reconcile_error",
    "96" => "system_malfunction",
    "97" => "transaction_timeout",
    "9G" => "blocked_by_cardholder",
    "000" => "approved",
    "001" => "honour_with_identification",
    "002" => "partial_approval",
    "100" => "declined",
    "101" => "expired_card",
    "106" => "pin_tries_exceeded",
    "109" => "invalid_merchant",
    "110" => "invalid_amount",
    "111" => "invalid_account_number",
    "115" => "function_not_supported",
    "117" => "invalid_pin",
    "119" => "transaction_not_permitted_cardholder",
    "122" => "invalid_cvv",
    "125" => "invalid_from_date",
    "130" => "identification_required",
    "181" => "format_error",
    "183" => "unsupported_currency",
    "187" => "card_replaced",
    "189" => "account_closed",
    "200" => "pickup_card",
    "911" => "transaction_timeout",
    "912" => "bank_unavailable"
  }
  @gateway_codes Map.values(@catalogue)
  @processor_codes Map.keys(@catalogue)
  @api_codes ~w(duplicate_reference transaction_not_found invalid_params)
  @api_types ~w(api_error validation_error processor_error)
  @statuses ~w(abandoned failed ongoing pending processing queued reversed success timeout)
  @fallback ~w(absent malformed unrecognized)
  @transports ~w(http timeout unavailable)
  @api_statuses ~w(ok error)
  @initialize_results ~w(oversized_response unrecognized_response invalid_binding invalid_capability unresolved)

  @diagnostic_matches Map.new(
                        [
                          @transports,
                          @api_statuses,
                          @api_types,
                          @api_codes,
                          @statuses,
                          @gateway_codes,
                          @processor_codes,
                          @initialize_results
                        ],
                        fn allowed ->
                          alternatives = Enum.map_join(allowed ++ @fallback, "|", &Regex.escape/1)
                          {allowed, Regex.compile!("\\A(?:" <> alternatives <> ")\\z")}
                        end
                      )

  @doc false
  def fields do
    [
      version: [type: :integer, allow_nil?: false, constraints: [min: 1, max: 1]],
      transport: values(@transports),
      http_status: [type: :integer, constraints: [min: 100, max: 599]],
      api_status: values(@api_statuses),
      api_type: values(@api_types),
      api_code: values(@api_codes),
      transaction_status: values(@statuses),
      gateway: values(@gateway_codes),
      processor: values(@processor_codes),
      processor_class: values(@gateway_codes),
      initialize_result: values(@initialize_results)
    ]
  end

  defp values(values) do
    [
      type: :string,
      constraints: [trim?: false, match: Map.fetch!(@diagnostic_matches, values)]
    ]
  end

  @doc "Classify a bounded HTTP status and its decoded API envelope."
  @spec http(100..599, term()) :: map()
  def http(status, envelope) when status in 100..599 do
    %{
      "version" => 1,
      "transport" => "http",
      "http_status" => status,
      "api_status" => api_status(envelope),
      "api_type" => bounded(field(envelope, "type"), @api_types, 32),
      "api_code" => bounded(field(envelope, "code"), @api_codes, 64)
    }
  end

  @doc "Decode provider JSON only when every object has unique member names."
  @spec decode_unique(binary()) :: {:ok, term()} | :error
  def decode_unique(body) when is_binary(body) do
    case Jason.decode(body, objects: :ordered_objects) do
      {:ok, object} -> {:ok, unique_members(object)}
      {:error, _} -> :error
    end
  catch
    :duplicate_member -> :error
  end

  # Preserve every member until uniqueness is checked, including objects inside arrays.
  defp unique_members(%Jason.OrderedObject{values: pairs}) do
    object = Map.new(pairs, fn {key, value} -> {key, unique_members(value)} end)
    if map_size(object) != length(pairs), do: throw(:duplicate_member)
    object
  end

  defp unique_members(list) when is_list(list), do: Enum.map(list, &unique_members/1)
  defp unique_members(value), do: value

  @doc false
  def decode_envelope(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, envelope} -> envelope
      _ -> nil
    end
  end

  def decode_envelope(_), do: nil

  @doc "Classify absence of an HTTP response without retaining exception data."
  @spec transport(term()) :: map()
  def transport(%{reason: reason}) when reason in [:timeout, :request_timeout],
    do: %{"version" => 1, "transport" => "timeout"}

  def transport(_), do: %{"version" => 1, "transport" => "unavailable"}

  if Mix.env() in [:dev, :test] do
    @doc false
    def initialize_failure(%Req.Response{status: status, body: body}, reason) do
      outcome =
        bounded(
          to_string(reason),
          ~w(oversized_response unrecognized_response invalid_binding invalid_capability),
          64
        )

      http(status, decode_envelope(body)) |> Map.put("initialize_result", outcome)
    end

    def initialize_failure(error, _), do: transport(error)
  end

  @doc "Classify the transaction status and both provider card response fields."
  @spec transaction(term()) :: map()
  def transaction(data) do
    processor = bounded(field(data, "response_code"), @processor_codes, 3)

    %{
      "version" => 1,
      "transaction_status" => bounded(field(data, "status"), @statuses, 32),
      "gateway" => bounded(field(data, "gateway_response_code"), @gateway_codes, 64),
      "processor" => processor,
      "processor_class" => Map.get(@catalogue, processor, processor)
    }
  end

  @doc "Check whether supplied card codes agree with an otherwise qualified success."
  @spec compatible_success?(map()) :: boolean()
  def compatible_success?(%{"gateway" => gateway, "processor_class" => processor}) do
    gateway in ["absent", "approved"] and processor in ["absent", "approved"]
  end

  defp api_status(%{"status" => true}), do: "ok"
  defp api_status(%{"status" => false}), do: "error"
  defp api_status(%{"status" => value}) when not is_nil(value), do: "malformed"
  defp api_status(_), do: "absent"

  defp field(map, key) when is_map(map), do: Map.get(map, key)
  defp field(_, _), do: nil

  defp bounded(nil, _, _), do: "absent"

  defp bounded(value, known, limit) when is_binary(value) and byte_size(value) in 1..limit//1 do
    if value in known, do: value, else: "unrecognized"
  end

  defp bounded(_, _, _), do: "malformed"
end
