defmodule NewYou.Learning.SubmissionImageTest do
  use ExUnit.Case, async: true

  alias NewYou.Learning.SubmissionImage
  alias Vix.Vips.{Image, Operation}

  test "small compressed files still have a decoded pixel limit" do
    for width <- [4000, 4001] do
      {:ok, image} = Operation.black(width, 4000)
      {:ok, bytes} = Image.write_to_buffer(image, ".png")
      assert byte_size(bytes) < SubmissionImage.max_bytes()
      assert is_binary(SubmissionImage.data_url(bytes)) == (width == 4000)
    end
  end
end
