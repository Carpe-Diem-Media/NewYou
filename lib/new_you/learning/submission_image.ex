defmodule NewYou.Learning.SubmissionImage do
  @moduledoc "Validates sample images before attachment and when completing a saved activity."

  @max_bytes 1_500_000
  def max_bytes, do: @max_bytes

  def data_url(bytes) do
    case format(bytes) do
      nil -> nil
      type -> "data:image/#{type};base64," <> Base.encode64(bytes)
    end
  end

  # Workspaces may contain uploads accepted by the old signature-only check.
  def valid?("data:image/jpeg;base64," <> data), do: valid_data?(data, "jpeg")
  def valid?("data:image/png;base64," <> data), do: valid_data?(data, "png")
  def valid?(_), do: false

  defp valid_data?(data, type) when byte_size(data) <= div(@max_bytes * 4, 3) do
    case Base.decode64(data) do
      {:ok, bytes} -> format(bytes) == type
      :error -> false
    end
  end

  defp valid_data?(_, _), do: false

  if Mix.env() in [:dev, :test] do
    alias Vix.Vips.{Image, Operation}

    @opts [access: :VIPS_ACCESS_SEQUENTIAL, "fail-on": :VIPS_FAIL_ON_WARNING]
    @png_end <<0, 0, 0, 0, "IEND", 174, 66, 96, 130>>
    @max_pixels 16_000_000

    defp format(bytes) when byte_size(bytes) > @max_bytes, do: nil

    defp format(<<255, 216, 255, _::binary>> = bytes) do
      if readable?(Operation.jpegload_buffer(bytes, @opts)), do: "jpeg"
    end

    defp format(<<137, 80, 78, 71, 13, 10, 26, 10, _::binary>> = bytes) do
      # The PNG decoder can finish reading pixels before reaching the end chunk.
      if String.ends_with?(bytes, @png_end) and readable?(Operation.pngload_buffer(bytes, @opts)),
        do: "png"
    end

    defp format(_), do: nil

    defp readable?({:ok, {image, _flags}}) do
      {width, height, _bands} = Image.shape(image)

      # Loading is lazy. Stream every pixel through a reduction after checking the dimensions.
      width * height <= @max_pixels and match?({:ok, _}, Operation.avg(image))
    end

    defp readable?({:error, _}), do: false
  else
    defp format(_), do: nil
  end
end
