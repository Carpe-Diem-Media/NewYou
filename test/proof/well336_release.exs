:prod = Mix.env()

for {module, function, arity} <- [
      {NewYou.Temperament, :save_progress, 3},
      {NewYou.Temperament, :resume_attempt, 2},
      {NewYou.Temperament, :preserve_attempt, 1},
      {NewYou.Entitlements, :claim_assessment, 2},
      {NewYou.Entitlements, :release_assessment, 2},
      {NewYou.Temperament, :start_attempt, 2},
      {NewYou.Temperament, :attempt_status, 2},
      {NewYou.Communications, :assessment_warning, 2},
      {NewYou.Communications, :run_assessment_reminders, 1},
      {NewYou.Communications, :execute_assessment_warning, 1},
      {NewYou.Entitlements, :locked_attempt_source, 2},
      {NewYou.Entitlements, :locked_attempt_source, 1}
    ] do
  true = Code.ensure_loaded?(module)
  false = function_exported?(module, function, arity)
end

false = Code.ensure_loaded?(NewYou.Temperament.Attempts)
false = Code.ensure_loaded?(NewYou.Content.AssessmentWarning)
false = Code.ensure_loaded?(NewYou.Communications.AssessmentInbox)
nil = Ash.Resource.Info.action(NewYou.Communications.AssessmentReminder, :resolve)

false = Code.ensure_loaded?(NewYou.Temperament.Progress)

for action <- [:claim, :release],
    do: nil = Ash.Resource.Info.action(NewYou.Entitlements.PlanRight, action)

for action <- [
      :save_progress,
      :preserve,
      :close_obligation,
      :start,
      :expire,
      :resolve_warning,
      :erase
    ],
    do: nil = Ash.Resource.Info.action(NewYou.Temperament.Attempt, action)

IO.puts("WELL-336 and WELL-341 TEST-only entry, warning and mutations absent in production")
