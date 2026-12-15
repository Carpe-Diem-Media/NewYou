defmodule NewYou.Proof.FreshMix do
  @moduledoc false

  def command(arguments) do
    cond do
      System.get_env("GITHUB_ACTIONS") == "true" ->
        {System.find_executable("mix"), arguments}

      System.get_env("NEWYOU_DISPOSABLE_TEST_ID") ->
        # The child inherits the explicit allocation and validates it at runtime.
        {System.find_executable("mise"), ["exec", "--", "mix" | arguments]}

      true ->
        {System.find_executable("mise"),
         ["exec", "--", "devcore-project", "run", "test", "--", "mix" | arguments]}
    end
  end
end
