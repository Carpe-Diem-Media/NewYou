defmodule NewYouWeb.SameCustomerBrowserProofTest do
  use ExUnit.Case, async: false
  alias NewYou.Temperament.SameCustomerBrowserProof, as: Proof
  alias Proof.StrictOriginEndpoint
  import Plug.Conn

  test "WELL-600 canonical operation and exact private phase sequence" do
    uuid = Ecto.UUID.generate()
    assert {:ok, "handoff", ^uuid} = Proof.transition(:operation, "operation:" <> uuid)

    assert Enum.reduce(~w(handoff denied started saved resumed foreign done), "handoff", fn frame,
                                                                                            phase ->
             assert {:ok, next, nil} = Proof.transition(phase, frame)
             next
           end) == :complete

    assert :error = Proof.transition(:operation, "operation:" <> String.upcase(uuid))
    assert :error = Proof.transition(:operation, "operation:00000000-0000-0000-0000-000000000000")
    assert :error = Proof.transition(:operation, "operation:" <> uuid <> "\n")
    assert :error = Proof.transition(:operation, "handoff")
    assert :error = Proof.transition("handoff", "operation:" <> uuid)
    assert :error = Proof.transition("saved", "foreign")
    assert :error = Proof.transition("saved", "saved\r")
    assert :error = Proof.transition("resumed", "saved")
    assert :error = Proof.transition(:complete, "done")
  end

  test "WELL-600 private protocol fails closed at absolute deadline and frame bounds" do
    assert Proof.frame_allowed?("handoff", 0, 9, 10)
    refute Proof.frame_allowed?("handoff", 0, 10, 10)
    refute Proof.frame_allowed?("handoff", 0, 11, 10)
    refute Proof.frame_allowed?("done", 8, 0, 10)
    refute Proof.frame_allowed?("done", -1, 0, 10)
    refute Proof.frame_allowed?(String.duplicate("x", 161), 0, 0, 10)
    refute Proof.frame_allowed?(nil, 0, 0, 10)
    assert Proof.terminal_allowed?(:complete, 8, 0, 9, 10)
    refute Proof.terminal_allowed?(:complete, 7, 0, 9, 10)
    refute Proof.terminal_allowed?(:saved, 8, 0, 9, 10)
    refute Proof.terminal_allowed?(:complete, 8, 1, 9, 10)
    refute Proof.terminal_allowed?(:complete, 8, 0, 10, 10)
    assert Proof.ack_allowed?(14_999, 20_000, 0)
    refute Proof.ack_allowed?(15_000, 20_000, 0)
    refute Proof.ack_allowed?(10, 10, 0)
  end

  defp assert_cleanup_authority do
    known = %{"123" => "old-birth"}
    assert Proof.cleanup_authority(%{}, known, true) == :gone
    assert Proof.cleanup_authority(%{}, known, false) == :wait
    assert Proof.cleanup_authority(%{"123" => "old-birth"}, known, false) == :signal
    assert Proof.cleanup_authority(%{"123" => "rebound"}, known, false) == :unconfirmed

    assert Proof.cleanup_authority(
             %{"123" => "old-birth", "456" => "rebound"},
             %{"123" => "old-birth", "456" => "prior"},
             false
           ) == :unconfirmed

    assert Proof.cleanup_authority(%{"123" => nil}, known, false) == :unconfirmed
    assert Proof.cleanup_authority(%{"456" => "foreign"}, known, false) == :unconfirmed
    assert Proof.cleanup_authority(%{"123" => "old-birth"}, known, true) == :unconfirmed
    assert Proof.cleanup_authority(%{}, known, :unknown) == :unconfirmed
  end

  defp assert_fixed_diagnostics do
    assert Proof.failure_category(11, 0) == {:environment, 0, :child_cleanup_not_flagged}
    assert Proof.failure_category(82, 2) == {:renderer_sandbox, 2, :child_cleanup_unconfirmed}
    assert Proof.failure_category(0, 3) == {:premature_exit, 3, :child_cleanup_not_flagged}
    assert Proof.failure_category(99, 8) == {:unknown_exit, 8, :child_cleanup_unconfirmed}
    assert Proof.failure_category(10, 9) == {:invalid_terminal, 0, :child_cleanup_unconfirmed}
    assert Proof.short_temp_path?("/proc/12345/fd/9")
    refute Proof.short_temp_path?("/tmp/proof")
    refute Proof.short_temp_path?("/proc/12345/fd/9/..")
    refute Proof.short_temp_path?("/proc/12345/fd/9\n")
    refute Proof.short_temp_path?(nil)
  end

  test "WELL-600 browser child carries no ambient database or agent authority" do
    assert_fixed_diagnostics()
    assert_cleanup_authority()

    ambient = %{
      "PATH" => "/pinned/bin",
      "HOME" => "/home/proof",
      "TMPDIR" => "/tmp/proof",
      "LANG" => "C",
      "TEST_DATABASE_PASSWORD" => "synthetic",
      "DEVCORE_VERIFY_DB_PASSWORD" => "synthetic",
      "SSH_AUTH_SOCK" => "synthetic",
      "GH_TOKEN" => "synthetic",
      "ARBITRARY_SECRET" => "synthetic"
    }

    result = Map.new(Proof.child_environment(ambient))
    assert result[~c"PATH"] == ~c"/pinned/bin"
    assert result[~c"HOME"] == ~c"/home/proof"
    assert result[~c"TMPDIR"] == ~c"/tmp/proof"
    assert result[~c"LANG"] == ~c"C"

    for name <-
          ~w(TEST_DATABASE_PASSWORD DEVCORE_VERIFY_DB_PASSWORD SSH_AUTH_SOCK GH_TOKEN ARBITRARY_SECRET),
        do: assert(result[String.to_charlist(name)] == false)
  end

  test "WELL-600 wrapper permits only exact listener origin without altering Phoenix connection" do
    port = 43219
    base = Plug.Test.conn(:get, "http://localhost:#{port}/checkout/en")
    assert StrictOriginEndpoint.allowed?(base, port)
    refute StrictOriginEndpoint.allowed?(base, nil)
    refute StrictOriginEndpoint.allowed?(base, port + 1)
    refute StrictOriginEndpoint.allowed?(%{base | host: "example.test"}, port)
    refute StrictOriginEndpoint.allowed?(%{base | scheme: :https}, port)
    refute StrictOriginEndpoint.allowed?(%{base | remote_ip: {10, 0, 0, 1}}, port)

    refute StrictOriginEndpoint.allowed?(
             put_req_header(base, "x-forwarded-host", "localhost"),
             port
           )

    refute StrictOriginEndpoint.allowed?(put_req_header(base, "origin", "null"), port)
    ws = Plug.Test.conn(:get, "http://localhost:#{port}/live/websocket")
    refute StrictOriginEndpoint.allowed?(ws, port)
    exact = put_req_header(ws, "origin", "http://localhost:#{port}")
    assert StrictOriginEndpoint.allowed?(exact, port)

    refute StrictOriginEndpoint.allowed?(
             %{exact | req_headers: [{"origin", "http://localhost:#{port}"} | exact.req_headers]},
             port
           )

    refute StrictOriginEndpoint.allowed?(put_req_header(base, "upgrade", "WebSocket"), port)
    # The denied route sends a fixed 403 without an Endpoint call.
    assert StrictOriginEndpoint.call(base, self()).status == 403
    {:ok, dead} = Agent.start_link(fn -> port end)
    Agent.stop(dead)
    assert StrictOriginEndpoint.call(base, dead).status == 403
  end

  # Distinct local-only supplemental identity. The declaration recognizes the
  # stock focus workspace; actual execution independently validates live
  # adapter ancestry, lock custody, exact allocation and cgroup before work.
  # Ordinary canonical and hosted suites retain all four pure controls above.
  if Proof.focus_candidate?() do
    @tag timeout: 120_000
    test "WELL-600 owned Chromium exits after nested fixture owner loss" do
      Proof.owner_loss()
    end

    for locale <- ~w(en af) do
      @locale locale
      @tag timeout: 120_000
      test "WELL-600 real Chromium same customer checkout and assessment (#{locale})" do
        Proof.run(@locale)
      end
    end
  end
end
