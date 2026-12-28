defmodule NewYou.Learning.Text do
  @moduledoc false
  def t("af", _, af), do: af
  def t(_, en, _), do: en
end
