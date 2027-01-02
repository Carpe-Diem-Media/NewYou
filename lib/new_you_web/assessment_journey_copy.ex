if Mix.env() == :test do
  defmodule NewYouWeb.AssessmentJourneyCopy do
    @moduledoc false
    # WELL-345 v0.2 scoped synthetic copy. Actual questions and choices are
    # separately resolved from the attempt's approved immutable publication.
    @content %{
      "en" => %{
        start: "Start your assessment",
        start_details: "You can save your answers and come back later.",
        start_button: "Start assessment",
        continue: "Continue your assessment",
        continue_details: "Pick up where you last saved.",
        question: "Question {current} of {total}",
        choose: "Choose one answer.",
        back: "Back",
        next: "Next",
        save: "Save progress",
        home: "Back to Home",
        validation: "Choose an answer before saving.",
        unsaved: "You have unsaved changes.",
        saving: "Saving your progress…",
        saved: "Your progress is saved.",
        failed: "We couldn’t save your changes. Try again.",
        uncertain:
          "We couldn’t confirm whether your changes were saved. Reconnect and check your saved progress.",
        stale: "There’s a newer saved version. Check your saved progress before continuing.",
        retry: "Try saving again",
        check: "Check saved progress",
        leave: "Leave without a confirmed save?",
        leave_details: "Your latest changes may be lost.",
        edit: "Keep editing",
        leave_home: "Go to Home",
        deadline: "Assessment deadline",
        deadline_details: "Your unfinished assessment expires at {deadline}.",
        expired: "This assessment attempt has expired. You can no longer edit it.",
        unavailable: "We can’t open this assessment right now. Go back to Home.",
        hold: "Your assessment is on hold. You can’t edit your answers right now.",
        feedback: "Optional feedback",
        save_feedback: "Save feedback",
        review_final: "Review saved answers",
        confirm_final: "Submit my assessment",
        final_details: "Submitting these saved answers closes editing for this assessment.",
        submit_uncertain:
          "Submission could not be confirmed. Check again before trying to submit."
      },
      "af" => %{
        start: "Begin met jou assessering",
        start_details: "Jy kan jou antwoorde stoor en later terugkom.",
        start_button: "Begin assessering",
        continue: "Gaan voort met jou assessering",
        continue_details: "Gaan voort waar jy laas gestoor het.",
        question: "Vraag {current} van {total}",
        choose: "Kies een antwoord.",
        back: "Terug",
        next: "Volgende",
        save: "Stoor jou vordering",
        home: "Terug na Tuis",
        validation: "Kies ’n antwoord voordat jy stoor.",
        unsaved: "Jy het veranderinge wat nog nie gestoor is nie.",
        saving: "Ons stoor jou vordering…",
        saved: "Jou vordering is gestoor.",
        failed: "Ons kon nie jou veranderinge stoor nie. Probeer weer.",
        uncertain:
          "Ons kon nie bevestig of jou veranderinge gestoor is nie. Gaan jou internetkonneksie na. Sodra jy weer aanlyn is, kyk of jou jongste antwoorde gestoor is.",
        stale:
          "Daar is ’n nuwer gestoorde weergawe. Gaan jou gestoorde vordering na voordat jy voortgaan.",
        retry: "Probeer weer stoor",
        check: "Gaan gestoorde vordering na",
        leave: "Wil jy weggaan sonder dat jou veranderinge as gestoor bevestig is?",
        leave_details: "Jy kan jou jongste veranderinge verloor.",
        edit: "Hou aan redigeer",
        leave_home: "Gaan na Tuis",
        deadline: "Sperdatum vir jou assessering",
        deadline_details: "Jou onvoltooide assessering verval op {deadline}.",
        expired: "Hierdie assesseringspoging het verval. Jy kan dit nie meer wysig nie.",
        unavailable: "Ons kan nie nou hierdie assessering oopmaak nie. Gaan terug na Tuis.",
        hold:
          "Jy kan nie op die oomblik aan jou assessering voortwerk nie. Jy kan ook nie nou jou antwoorde wysig nie.",
        feedback: "Opsionele terugvoer",
        save_feedback: "Stoor terugvoer",
        review_final: "Gaan gestoorde antwoorde na",
        confirm_final: "Dien my assessering in",
        final_details:
          "As jy hierdie gestoorde antwoorde indien, kan jy nie hierdie assessering verder wysig nie.",
        submit_uncertain:
          "Die indiening kon nie bevestig word nie. Gaan weer na voordat jy probeer indien."
      }
    }
    def fetch(locale), do: Map.fetch(@content, locale)
  end
end
