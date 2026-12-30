defmodule NewYou.Programmes.StudioAuthorityTest do
  use NewYou.DataCase, async: false

  alias NewYou.Programmes

  test "the proof is closed without explicit disposable TEST enablement" do
    id = Ash.UUID.generate()
    assert {:error, :forbidden} = Programmes.establish_fixture(id)
    assert {:error, :forbidden} = Programmes.read_assigned(%{}, id)

    assert {:error, :forbidden} =
             Programmes.rename(%{}, id, %{working_name: "Draft"}, Ash.UUID.generate())

    assert {:ok, nil} = Programmes.fixture_state(id)
  end
end
