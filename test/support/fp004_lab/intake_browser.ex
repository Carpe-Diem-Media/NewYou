defmodule NewYou.FP004Lab.IntakeBrowser do
  @moduledoc false
  # Unmounted HTML seam for disposable synthetic TEST. No application router,
  # public actor, approved notice, or actual health field is provided here.
  import Plug.Conn
  alias NewYou.FP004Lab.IntakeBrowserDraft

  @copy %{
    "en" => %{
      title: "Synthetic intake lab",
      notice: "Fixture choices only. Do not enter personal information.",
      field: "Fixture choice",
      negative: "Example A",
      present: "Example B",
      unknown: "Not sure",
      submit: "Save fixture",
      empty: "No fixture saved.",
      saved: "Fixture saved.",
      unchanged: "This fixture choice is already saved.",
      resumed: "Restored the owner’s saved fixture.",
      unresolved: "Review the current fixture state before continuing.",
      invalid: "The fixture was not saved. Choose an example.",
      conflict: "The fixture was not replaced. Check the saved state."
    },
    "af" => %{
      title: "Sintetiese innaamlaboratorium",
      notice: "Slegs toetskeuses. Moenie persoonlike inligting invoer nie.",
      field: "Toetskeuse",
      negative: "Voorbeeld A",
      present: "Voorbeeld B",
      unknown: "Nie seker nie",
      submit: "Stoor toetskeuse",
      empty: "Geen toetskeuse is gestoor nie.",
      saved: "Toetskeuse gestoor.",
      unchanged: "Hierdie toetskeuse is reeds gestoor.",
      resumed: "Die eienaar se gestoorde toetskeuse is herstel.",
      unresolved: "Gaan die huidige toetsstatus na voordat jy voortgaan.",
      invalid: "Die toetskeuse is nie gestoor nie. Kies ’n voorbeeld.",
      conflict: "Die toetskeuse is nie vervang nie. Gaan die gestoorde status na."
    }
  }

  def init(opts), do: opts

  def call(conn, _) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    with id when is_binary(id) and id != "" <- System.get_env("NEWYOU_DISPOSABLE_TEST_ID"),
         %{subject: subject, credentials: credentials, locale: locale} <-
           conn.private[:fp004_lab_context],
         true <- is_map_key(@copy, locale),
         ["intake-lab"] <- conn.path_info,
         "" <- conn.query_string,
         {:ok, projection} <- IntakeBrowserDraft.read(subject, credentials) do
      respond(conn, subject, credentials, locale, projection)
    else
      _ -> send_resp(conn, 404, "")
    end
  end

  defp respond(%{method: "GET"} = conn, _, _, locale, projection) do
    page(conn, locale, projection, 200, progress_state(projection))
  end

  defp respond(%{method: "POST"} = conn, subject, credentials, locale, before) do
    with %{"operation_id" => operation, "value" => value, "basis" => basis} = params
         when map_size(params) == 3 and is_binary(basis) <-
           conn.params,
         true <- value in ["negative", "present", "unknown"],
         {:ok, ^operation} <- Ecto.UUID.cast(operation) do
      result = IntakeBrowserDraft.save(subject, credentials, operation, value, basis)
      respond_to_save(result, conn, subject, credentials, locale, value)
    else
      _ -> page(conn, locale, before, 422, :invalid)
    end
  end

  defp respond(conn, _, _, _, _), do: send_resp(conn, 404, "")

  # Recheck fresh authority and current owner state after an accepted write.
  # An accepted observation can still leave conflict.
  defp respond_to_save({:ok, receipt}, conn, subject, credentials, locale, value) do
    case IntakeBrowserDraft.read(subject, credentials) do
      {:ok, %{fields: %{weight: ^value}} = current} ->
        page(
          conn,
          locale,
          current,
          200,
          IntakeBrowserDraft.receipt_state(receipt, current.current_event_id)
        )

      {:ok, current} ->
        page(conn, locale, current, 200, progress_state(current))

      _ ->
        send_resp(conn, 404, "")
    end
  end

  defp respond_to_save({:error, reason}, conn, subject, credentials, locale, _value)
       when reason in [:invalid_payload, :invalid_lineage, :replay_mismatch] do
    case IntakeBrowserDraft.read(subject, credentials) do
      {:ok, current} -> page(conn, locale, current, 409, :conflict)
      _ -> send_resp(conn, 404, "")
    end
  end

  defp respond_to_save(_, conn, _, _, _, _), do: send_resp(conn, 404, "")

  defp progress_state(%{fields: %{weight: :missing}}), do: :empty
  defp progress_state(%{fields: %{weight: :conflict}}), do: :unresolved
  defp progress_state(_), do: :resumed

  defp page(
         conn,
         locale,
         %{version: version, fields: %{weight: weight}, form_basis: basis},
         status,
         state
       ) do
    copy = @copy[locale]
    operation = Ecto.UUID.generate()
    role = if status >= 400, do: "alert", else: "status"

    # Only fixed, lab-owned strings, a server-generated UUID, an integer and
    # closed enums interpolate into the HTML. No request parameters are echoed.
    html = """
    <!doctype html>
    <html lang="#{locale}">
    <head><meta charset="utf-8"><title>#{copy.title}</title></head>
    <body>
    <main data-state="#{state}" data-revision="#{version}">
    <h1>#{copy.title}</h1>
    <p>#{copy.notice}</p>
    <p role="#{role}">#{Map.fetch!(copy, state)}</p>
    <form method="post">
    <input type="hidden" name="basis" value="#{basis}">
    <input type="hidden" name="operation_id" value="#{operation}">
    <fieldset><legend>#{copy.field}</legend>
    #{choice("negative", copy.negative, weight)}
    #{choice("present", copy.present, weight)}
    #{choice("unknown", copy.unknown, weight)}
    </fieldset>
    <button type="submit">#{copy.submit}</button>
    </form>
    </main>
    </body>
    </html>
    """

    conn
    |> put_resp_content_type("text/html")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> send_resp(status, html)
  end

  defp choice(value, label, selected) do
    checked = if selected == value, do: " checked", else: ""

    ~s(<label><input type="radio" name="value" value="#{value}"#{checked} required>#{label}</label>)
  end
end
