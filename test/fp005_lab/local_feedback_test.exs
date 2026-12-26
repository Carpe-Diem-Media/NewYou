defmodule FP005Lab.LocalFeedbackTest do
  use ExUnit.Case, async: true

  import Plug.Conn, only: [get_resp_header: 2, put_req_header: 3]
  import Plug.Test, only: [conn: 2, conn: 3]
  alias FP005Lab.Local

  @origin "http://127.0.0.1:4000"
  @url @origin <> "/"

  test "a known outage gives the same fixed bilingual recovery page on GET and POST" do
    get = request(:editor, {:error, :unavailable})
    assert get.status == 503
    assert get_resp_header(get, "cache-control") == ["no-store"]
    assert get.resp_body =~ "Temporarily unavailable."
    assert get.resp_body =~ "Tydelik onbeskikbaar."
    assert_status_link_only(get)

    for failure <- [:unavailable, :write_failed, :delivery_unavailable] do
      role = if failure == :delivery_unavailable, do: :commerce, else: :editor
      post = submit(view(role), {:error, :unavailable}, failure)
      assert {post.status, post.resp_body} == {503, get.resp_body}
      assert_received {:command, 7, _action}
    end

    assert request(:editor, {:ok, view(:editor)}).status == 200
    refute_received {:command, _, _}
  end

  test "pending settlement directs the operator to GET current status without resubmitting" do
    commerce = view(:commerce)
    pending = %{commerce | status: :settling, version: 8}
    response = submit(commerce, {:ok, pending}, :delivery_unavailable)

    assert response.status == 503
    assert response.resp_body =~ "Settlement could not be confirmed."
    assert response.resp_body =~ "Afhandeling kon nie bevestig word nie."
    assert_status_link_only(response)
    assert_received {:command, 7, "settle"}

    status = request(:commerce, {:ok, pending})
    assert status.status == 200
    assert status.resp_body =~ "Reconcile the pending correction"
    refute status.resp_body =~ "Correction acknowledged and right closed"
    refute_received {:command, _, _}
  end

  test "denied and unclassified reads stay blank even after a known temporary failure" do
    editor = view(:editor)

    for reason <- [:denied, :unexpected] do
      read = {:error, reason}
      assert_denial(request(:editor, read))
      assert_denial(submit(editor, read, :write_failed))
      assert_denial(submit(view(:commerce), read, :delivery_unavailable))
    end

    assert_denial(submit(editor, {:error, :unavailable}, :denied))
    assert_denial(submit(editor, {:error, :unavailable}, :unexpected))
  end

  test "available English and Afrikaans views distinguish invalid, stale and temporary outcomes" do
    for {locale, invalid, stale, temporary} <- [
          {:en, "This choice is not allowed or invalid.", "Check the current version.",
           "Check the current status before retrying."},
          {:af, "Die keuse is ongeldig of word nie toegelaat nie.",
           "Gaan die huidige weergawe na.", "Gaan die huidige status na voor jy weer probeer."}
        ] do
      editor = %{view(:editor) | locale: locale}

      for {reason, status, message} <- [
            {:invalid, 422, invalid},
            {:stale, 409, stale},
            {:write_failed, 503, temporary}
          ] do
        response = submit(editor, {:ok, editor}, reason)
        assert response.status == status
        assert response.resp_body =~ message
        assert_received {:command, 7, "save"}
        refute_received {:command, _, _}
      end
    end
  end

  test "Commerce rejections carry both languages for its fixed English view" do
    commerce = view(:commerce)

    for {reason, status, en, af} <- [
          {:stale, 409, "Changes weren’t saved. Check the current version.",
           "Nie gestoor nie. Gaan die huidige weergawe na."},
          {:invalid, 422, "This choice is not allowed or invalid.",
           "Die keuse is ongeldig of word nie toegelaat nie."},
          {:unavailable, 503, "Check the current status before retrying.",
           "Gaan die huidige status na voor jy weer probeer."}
        ] do
      response = submit(commerce, {:ok, commerce}, reason)
      assert response.status == status
      assert response.resp_body =~ en
      assert response.resp_body =~ af
      assert_received {:command, 7, "settle"}
      refute_received {:command, _, _}
    end
  end

  test "a malformed or unsigned token is denied without content or a command" do
    for role <- [:editor, :commerce], token <- ["invalid", "seven.mac", "7.invalid"] do
      body = URI.encode_query(%{"action" => "settle", "token" => token})

      conn(:post, @url, body)
      |> put_req_header("origin", @origin)
      |> Local.call(options(role, {:ok, view(role)}, :stale))
      |> assert_denial()

      refute_received {:command, _, _}
    end
  end

  defp assert_status_link_only(response) do
    assert response.resp_body =~ ~s(href="/")
    refute response.resp_body =~ "<form"
    refute response.resp_body =~ "token"
    refute response.resp_body =~ "Fictional draft"
    refute response.resp_body =~ "Synthetic settlement"
    refute response.resp_body =~ "Refunded"
  end

  defp assert_denial(response), do: assert({response.status, response.resp_body} == {403, ""})

  defp view(:commerce), do: %{role: :commerce, version: 7, locale: :en, status: :refund_pending}

  defp view(:editor) do
    %{
      role: :editor,
      version: 7,
      locale: :en,
      revision: 1,
      published: false,
      draft: %{en: "Fictional draft", af: "Fiktiewe konsep"}
    }
  end

  defp request(role, read), do: Local.call(conn(:get, @url), options(role, read, :unused))

  defp submit(initial, read, failure) do
    form = request(initial.role, {:ok, initial})
    [_, token] = Regex.run(~r/name="token" value="([^"]+)"/, form.resp_body)
    action = if initial.role == :commerce, do: "settle", else: "save"
    body = URI.encode_query(%{"action" => action, "token" => token, "en" => "One", "af" => "Een"})

    conn(:post, @url, body)
    |> put_req_header("origin", @origin)
    |> Local.call(options(initial.role, read, failure))
  end

  defp options(role, read, failure) do
    perform = fn version, %{"action" => action} ->
      send(self(), {:command, version, action})
      {:error, failure}
    end

    {role, "fictional lab key", fn -> read end, perform}
  end
end
