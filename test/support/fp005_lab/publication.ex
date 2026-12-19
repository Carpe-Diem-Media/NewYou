defmodule FP005Lab.Publication do
  @moduledoc """
  Test-only publication operations over the synthetic editorial model.
  Approvals and actor scopes are fixture inputs, not production authority.
  """
  alias FP005Lab.Editorial

  def new(item), do: Editorial.new(item)
  def save(state, revision, actor), do: Editorial.save(state, %{revision: revision}, actor)

  def cut(state, revision, shared, en, af, actor),
    do: Editorial.cut(state, revision, shared, en, af, actor)

  def approve(state, shared, locale, actor), do: Editorial.approve(state, shared, locale, actor)
  def revoke(state, shared, locale, actor), do: Editorial.revoke(state, shared, locale, actor)

  def withdraw(state, shared, command, actor),
    do: Editorial.withdraw(state, shared, command, actor)

  def publish(state, %{target: target, predecessor: predecessor, due: due, now: now, actor: actor})
      when is_integer(due) and is_integer(now) do
    with {:ok, scheduled} <- Editorial.schedule(state, target, predecessor, due, actor) do
      Editorial.execute(scheduled, now)
    end
  end

  def publish(_, _), do: {:error, :invalid}
end
