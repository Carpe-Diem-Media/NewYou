defmodule NewYou.CampaignConnectionTest do
  use ExUnit.Case, async: true

  alias NewYou.CampaignConnection

  @binding %{
    database: "campaign_test",
    runtime_role: "campaign_runtime",
    expected_owner: "campaign_owner",
    marker: "campaign-marker",
    expires_at: 2_000
  }
  @accepted {:ok, %Postgrex.Result{rows: [[true]]}}
  @message "Campaign database identity could not be verified"

  test "accepts only an affirmative identity result before expiry" do
    assert :ok = CampaignConnection.verify_result!(@binding, @accepted, 1_999)

    for result <- [
          {:ok, %Postgrex.Result{rows: [[false]]}},
          {:ok, %Postgrex.Result{rows: []}},
          {:error, :private_detail},
          :unexpected
        ] do
      assert_raise RuntimeError, @message, fn ->
        CampaignConnection.verify_result!(@binding, result, 1_999)
      end
    end
  end

  test "rejects expired and malformed bindings without exposing values" do
    for binding <- [
          @binding,
          Map.delete(@binding, :marker),
          %{@binding | marker: ""},
          %{@binding | expires_at: "private"}
        ] do
      assert_raise RuntimeError, @message, fn ->
        CampaignConnection.verify_result!(binding, @accepted, 2_000)
      end
    end
  end

  test "terminates the callback task when verification fails" do
    {pid, ref} = spawn_monitor(fn -> CampaignConnection.after_connect!(:invalid, @binding) end)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}
  end

  test "rejects an unavailable connection without exposing its error" do
    binding = %{@binding | expires_at: System.system_time(:second) + 60}

    assert_raise RuntimeError, @message, fn ->
      CampaignConnection.verify!(:not_a_connection, binding)
    end
  end

  test "storage and alternative targets are rejected before connect" do
    binding =
      Map.merge(@binding, %{
        port: 55_438,
        password: "synthetic",
        expires_at: System.system_time(:second) + 60
      })

    opts = NewYou.CampaignBinding.repo_options(binding)
    assert ^opts = NewYou.CampaignBinding.configure_connection(opts, binding)

    for {key, value} <- [
          database: "postgres",
          port: 55_432,
          username: "devcore_campaign_admin",
          socket: "/tmp/.s.PGSQL.55438",
          endpoints: [{"127.0.0.1", 55_433}]
        ] do
      assert {:error, %ArgumentError{}} =
               NewYou.CampaignBinding.configure_connection(Keyword.put(opts, key, value), binding)
    end
  end
end
