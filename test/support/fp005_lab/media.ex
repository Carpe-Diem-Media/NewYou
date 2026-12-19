defmodule FP005Lab.Media do
  @moduledoc "One protected, fictional asset shared by the workspace's bilingual revisions."
  @bytes ~s|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 80 60"><path d="M6 26h68a34 34 0 0 1-68 0" fill="#0061ef"/><path d="M40 23Q10 23 17 4Q41 4 40 23M44 23Q43 4 65 6Q65 24 44 23" fill="#297355"/></svg>|
  @id :crypto.hash(:sha256, @bytes)

  def new(scope) do
    %{
      id: @id,
      scope: scope,
      bytes: @bytes,
      provenance: :synthetic,
      scan: :clean,
      rights: :granted,
      expires_at: nil
    }
  end

  def allowed?(
        %{
          id: @id,
          scope: scope,
          bytes: @bytes,
          provenance: :synthetic,
          scan: :clean,
          rights: :granted,
          expires_at: expiry
        },
        scope,
        @id,
        now
      ),
      do: is_nil(expiry) or (is_integer(expiry) and now < expiry)

  def allowed?(_, _, _, _), do: false
end
