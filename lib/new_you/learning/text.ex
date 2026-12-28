defmodule NewYou.Learning.Text do
  @moduledoc false
  def t("af", _, af), do: af
  def t(_, en, _), do: en
  def learner_label(person), do: "#{person["name"]} · #{person["email"]}"

  def draft_label(lang, course),
    do: "#{t(lang, "Draft", "Konsep")} #{String.slice(course["id"], 0, 6)}"

  def course_label(lang, course) do
    count = length(NewYou.Learning.Course.lessons(course))
    unit = if count == 1, do: t(lang, "lesson", "les"), else: t(lang, "lessons", "lesse")
    "#{course["title"]} · #{count} #{unit} · #{draft_label(lang, course)}"
  end

  def edition_label(lang, edition) do
    "#{edition["name"]} · #{t(lang, "Version", "Weergawe")} #{edition["version"]}"
  end
end
