defmodule NewYou.Learning.Text do
  @moduledoc false
  def t("af", _, af), do: af
  def t(_, en, _), do: en
  def learner_label(person), do: "#{person["name"]} · #{person["email"]}"

  def edition_label(lang, edition) do
    "#{edition["name"]} · #{t(lang, "Version", "Weergawe")} #{edition["version"]}"
  end
end
