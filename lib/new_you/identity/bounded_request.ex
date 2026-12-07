defmodule NewYou.Identity.BoundedRequest do
  @moduledoc false

  def run(supervisor, work_fun, work_timeout_ms, response_floor_ms) do
    started = System.monotonic_time(:millisecond)
    deadline = started + work_timeout_ms
    response_at = started + response_floor_ms

    try do
      callback = request_callback(work_fun)

      task =
        Task.Supervisor.async_nolink(
          supervisor,
          fn -> bounded_request(callback, deadline) end
        )

      Task.yield(task, remaining(deadline)) || Task.shutdown(task, :brutal_kill)
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    after
      # Pad every outcome after work finishes or cancellation, outside all locks.
      # Host/scheduler pauses are outside this deliberate timing treatment.
      Process.sleep(remaining(response_at))
    end

    :ok
  end

  defp bounded_request(callback, deadline) do
    if remaining(deadline) > 0 do
      # An unlinked one-shot timer survives caller death. The worker cannot keep
      # issuing after its deadline merely because the request process vanished.
      {:ok, timer} = :timer.kill_after(remaining(deadline))

      try do
        callback.()
      rescue
        _ -> :ok
      catch
        _, _ -> :ok
      after
        :timer.cancel(timer)
      end
    end

    :ok
  end

  defp remaining(deadline), do: max(deadline - System.monotonic_time(:millisecond), 0)

  if Mix.env() == :test do
    defp request_callback(callback), do: NewYou.Proof.RegistrationSeam.inherit(callback)
  else
    defp request_callback(callback), do: callback
  end
end
