defmodule NewYou.FP004Lab.WorkReceiptProof do
  @moduledoc """
  Read-only rendering of one pinned synthetic source fact, not a Work queue.
  The test harness supplies an independent source read. This function cannot
  read the database, issue a grant, acknowledge a consequence, or change a hold.
  An absent, changed or unavailable source is never evidence of completion.
  """

  alias NewYou.FP004Lab.Protocol.Impact

  def observe(
        {decision, id},
        {:ok, %Impact{id: id, decision_id: decision, __meta__: %{state: :loaded}}}
      )
      when is_binary(id) and is_binary(decision),
      do: {:ok, :fixture_receipt_present}

  def observe(_, _), do: {:error, :unavailable}
end
