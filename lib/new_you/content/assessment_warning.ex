if Mix.env() == :test do
  defmodule NewYou.Content.AssessmentWarning do
    @moduledoc false
    @dir "docs/delivery/content-evidence/content_media/assessment_expiry_messages"
    @source Path.join(@dir, "FP-003-VS-03-T01_EXPIRY_WARNING_COPY_CANDIDATE_v0.1.0.json")
    @approval Path.join(@dir, "FP003_ASSESSMENT_EXPIRY_WARNING_COPY_APPROVED_v0.1.0.json")
    @external_resource @source
    @external_resource @approval
    source = File.read!(@source)
    approval = File.read!(@approval)
    digest = fn data -> Base.encode16(:crypto.hash(:sha256, data), case: :lower) end
    "5774d10afb3a94a4da56df588e471190c9b8dd6a9f73e58e297803e95a60cf99" = digest.(approval)
    grant = Jason.decode!(approval)
    true = digest.(source) == grant["source_candidate"]["sha256"]
    true = Jason.decode!(source)["copy_items"] == grant["copy_items"]
    @items grant["copy_items"]
    def render(locale, deadline) when locale in ["en", "af"] do
      [subject, body] = @items

      format =
        if locale == "af", do: "%Y-%m-%d %H:%M:%S.%f SAST", else: "%d/%m/%Y %H:%M:%S.%f SAST"

      time = deadline |> DateTime.add(2, :hour) |> Calendar.strftime(format)

      %{
        subject: subject[locale]["text"],
        body: String.replace(body[locale]["text"], "{{deadline}}", time)
      }
    end
  end
end
