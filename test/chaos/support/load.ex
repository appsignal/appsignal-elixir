defmodule AppsignalTest.Chaos.Load do
  @moduledoc """
  Light, continuous load in the VM a chaos case boots, as an application's
  requests would put on AppSignal: every tick, a new process ends a span
  through the OpenTelemetry API, named `load <n>` with a rising `n`, records a
  span through `Appsignal.instrument/2` and increments a custom metric. With
  `:finch_url` set in the `:appsignal_chaos` application environment, it also
  sends a request there through `Appsignal.Transmitter`, as check-ins do.

  It records how many of those calls raised or exited, which an application
  would see as failed requests, and how long the slowest took, which it would
  see as slow ones. A call that does not return keeps its process waiting,
  without holding up the next tick.
  """

  use GenServer

  @tick 50
  @recorders [
    Appsignal.Test.Nif,
    Appsignal.Test.Tracer,
    Appsignal.Test.Span,
    Appsignal.Test.Monitor
  ]

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def resume, do: GenServer.call(__MODULE__, :resume)
  def pause, do: GenServer.call(__MODULE__, :pause)

  @doc "The last `n` it used, and what it recorded."
  def stats, do: GenServer.call(__MODULE__, :stats)

  @doc false
  def work(load, seq) do
    started = System.monotonic_time()

    result =
      try do
        tracer = :opentelemetry.get_tracer(:appsignal_chaos)
        :otel_span.end_span(:otel_tracer.start_span(tracer, "load #{seq}", %{}))
        Appsignal.instrument("load", fn -> :ok end)
        Appsignal.increment_counter("chaos_load", 1)
        transmit(Application.get_env(:appsignal_chaos, :finch_url))
      catch
        kind, reason -> {:error, "#{kind}: #{reason |> inspect() |> String.slice(0, 300)}"}
      end

    us = System.convert_time_unit(System.monotonic_time() - started, :native, :microsecond)
    send(load, {:done, self(), us, result})
  end

  defp transmit(nil), do: :ok

  defp transmit(url) do
    case Appsignal.Transmitter.request(:post, url) do
      {:ok, _response} -> :ok
      {:error, error} -> {:returned, error |> inspect() |> String.slice(0, 200)}
    end
  end

  @impl true
  def init(nil) do
    {:ok,
     %{
       seq: 0,
       running: false,
       timer: nil,
       inflight: %{},
       calls: 0,
       errors: 0,
       error_samples: [],
       returned_errors: 0,
       returned_samples: [],
       max_latency_us: 0
     }}
  end

  @impl true
  def handle_call(:resume, _from, %{running: true} = state), do: {:reply, :ok, state}

  def handle_call(:resume, _from, state) do
    {:reply, :ok, schedule(%{state | running: true})}
  end

  def handle_call(:pause, _from, state) do
    if state.timer, do: Process.cancel_timer(state.timer)
    {:reply, :ok, %{state | running: false, timer: nil}}
  end

  def handle_call(:stats, _from, state) do
    stats =
      state
      |> Map.take([
        :seq,
        :calls,
        :errors,
        :error_samples,
        :returned_errors,
        :returned_samples,
        :max_latency_us
      ])
      |> Map.put(:inflight, map_size(state.inflight))
      |> Map.put(:oldest_inflight_ms, oldest(state.inflight))

    {:reply, stats, state}
  end

  @impl true
  def handle_info(:tick, %{running: true} = state) do
    seq = state.seq + 1
    pid = spawn(__MODULE__, :work, [self(), seq])
    # The test recorders keep every call, which would grow the VM's memory
    # for as long as the load runs.
    Enum.each(@recorders, &reset/1)

    {:noreply,
     schedule(%{
       state
       | seq: seq,
         inflight: Map.put(state.inflight, pid, System.monotonic_time())
     })}
  end

  def handle_info(:tick, state), do: {:noreply, state}

  def handle_info({:done, pid, us, result}, state) do
    state = %{
      state
      | inflight: Map.delete(state.inflight, pid),
        calls: state.calls + 1,
        max_latency_us: max(state.max_latency_us, us)
    }

    case result do
      :ok ->
        {:noreply, state}

      {:error, error} ->
        samples = Enum.take(Enum.uniq([error | state.error_samples]), 5)
        {:noreply, %{state | errors: state.errors + 1, error_samples: samples}}

      {:returned, error} ->
        samples = Enum.take(Enum.uniq([error | state.returned_samples]), 5)

        {:noreply,
         %{state | returned_errors: state.returned_errors + 1, returned_samples: samples}}
    end
  end

  defp schedule(state) do
    %{state | timer: Process.send_after(self(), :tick, @tick)}
  end

  defp reset(recorder) do
    if Process.whereis(recorder), do: Agent.cast(recorder, fn _calls -> %{} end)
  end

  defp oldest(inflight) when map_size(inflight) == 0, do: 0

  defp oldest(inflight) do
    started = inflight |> Map.values() |> Enum.min()
    System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)
  end
end
