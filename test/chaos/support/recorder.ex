defmodule AppsignalTest.Chaos.Recorder do
  @moduledoc """
  Records, in the VM a chaos case boots, what the case reads back afterwards:
  how often OpenTelemetry starts and how long each start takes, the
  `:persistent_term` writes, and every log line, from `Logger` and from
  `Appsignal.IntegrationLogger`.

  It counts calls by tracing them, and writes the log lines to a file as they
  come, so they survive a case that stops the VM.
  """

  use GenServer

  @max_lines 5_000

  @calls [
    {Appsignal.OpenTelemetry.SDK, :start_link, 0},
    {:opentelemetry_app, :start, 2}
  ]

  @counted [
    {:persistent_term, :put, 2},
    {:persistent_term, :erase, 1},
    {FakeIO, :puts, 2},
    {FakeFile, :write, 3}
  ]

  def start_link(log_path) do
    GenServer.start_link(__MODULE__, log_path, name: __MODULE__)
  end

  @doc "What it recorded so far."
  def stats, do: GenServer.call(__MODULE__, :stats, 30_000)

  @doc "The time on the log lines' clock: milliseconds since it started."
  def now, do: GenServer.call(__MODULE__, :now)

  @doc "The file it writes the log lines to."
  def device, do: GenServer.call(__MODULE__, :device)

  @impl true
  def init(log_path) do
    File.mkdir_p!(Path.dirname(log_path))
    {:ok, device} = File.open(log_path, [:write, :utf8])
    lines = :counters.new(1, [])

    :ok =
      :logger.add_handler(:chaos, AppsignalTest.Chaos.LogHandler, %{
        config: %{device: device, lines: lines, started: System.monotonic_time()},
        filters: [progress: {&:logger_filters.progress/2, :stop}]
      })

    _ = :logger.remove_handler(:default)

    for {module, _, _} <- @calls ++ @counted, do: Code.ensure_loaded(module)
    for mfa <- @calls, do: :erlang.trace_pattern(mfa, [{:_, [], [{:return_trace}]}], [:global])
    for mfa <- @counted, do: :erlang.trace_pattern(mfa, true, [:global])
    _ = :erlang.trace(:all, true, [:call, :monotonic_timestamp, {:tracer, self()}])

    {:ok,
     %{
       device: device,
       lines: lines,
       started: System.monotonic_time(),
       pending: %{},
       sdk_starts: 0,
       sdk_started: 0,
       sdk_ignored: 0,
       sdk_start_ms: [],
       otel_starts: 0,
       otel_start_ms: [],
       persistent_term_puts: 0,
       persistent_term_erases: 0,
       persistent_term_keys: %{}
     }}
  end

  @impl true
  def handle_call(:stats, _from, state) do
    stats =
      state
      |> Map.take([
        :sdk_starts,
        :sdk_started,
        :sdk_ignored,
        :otel_starts,
        :persistent_term_puts,
        :persistent_term_erases
      ])
      |> Map.put(:otel_start_ms, Enum.reverse(state.otel_start_ms))
      |> Map.put(:sdk_start_ms, Enum.reverse(state.sdk_start_ms))
      |> Map.put(:persistent_term_keys, state.persistent_term_keys)
      |> Map.put(:log_lines, :counters.get(state.lines, 1))

    {:reply, stats, state}
  end

  def handle_call(:device, _from, state), do: {:reply, state.device, state}

  def handle_call(:now, _from, state) do
    {:reply,
     System.convert_time_unit(System.monotonic_time() - state.started, :native, :millisecond),
     state}
  end

  @impl true
  def handle_info({:trace_ts, pid, :call, {module, function, args}, time}, state) do
    {:noreply, call(module, function, args, pid, time, state)}
  end

  def handle_info({:trace_ts, pid, :return_from, {module, function, _arity}, value, time}, state) do
    {:noreply, return(module, function, value, pid, time, state)}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp call(Appsignal.OpenTelemetry.SDK, :start_link, [], pid, time, state) do
    %{
      state
      | sdk_starts: state.sdk_starts + 1,
        pending: Map.put(state.pending, {pid, :sdk}, time)
    }
  end

  defp call(:opentelemetry_app, :start, _args, pid, time, state) do
    %{
      state
      | otel_starts: state.otel_starts + 1,
        pending: Map.put(state.pending, {pid, :otel}, time)
    }
  end

  defp call(:persistent_term, :put, [key, _value], _pid, _time, state) do
    key = key |> inspect() |> String.slice(0, 80)

    %{
      state
      | persistent_term_puts: state.persistent_term_puts + 1,
        persistent_term_keys: Map.update(state.persistent_term_keys, key, 1, &(&1 + 1))
    }
  end

  defp call(:persistent_term, :erase, _args, _pid, _time, state) do
    %{state | persistent_term_erases: state.persistent_term_erases + 1}
  end

  defp call(FakeIO, :puts, [_device, message], _pid, time, state) do
    line(state, time, "integration: " <> String.trim(message))
  end

  defp call(FakeFile, :write, [_path, message, _options], _pid, time, state) do
    line(state, time, "integration: " <> String.trim(message))
  end

  defp call(_module, _function, _args, _pid, _time, state), do: state

  defp return(Appsignal.OpenTelemetry.SDK, :start_link, value, pid, time, state) do
    state =
      case value do
        {:ok, _sdk} -> %{state | sdk_started: state.sdk_started + 1}
        _ignored -> %{state | sdk_ignored: state.sdk_ignored + 1}
      end

    {ms, pending} = took(state.pending, {pid, :sdk}, time)
    %{state | pending: pending, sdk_start_ms: Enum.reject([ms | state.sdk_start_ms], &is_nil/1)}
  end

  defp return(:opentelemetry_app, :start, _value, pid, time, state) do
    {ms, pending} = took(state.pending, {pid, :otel}, time)
    %{state | pending: pending, otel_start_ms: Enum.reject([ms | state.otel_start_ms], &is_nil/1)}
  end

  defp return(_module, _function, _value, _pid, _time, state), do: state

  defp took(pending, key, time) do
    case Map.pop(pending, key) do
      {nil, pending} ->
        {nil, pending}

      {started, pending} ->
        ms = System.convert_time_unit(time - started, :native, :microsecond) / 1_000
        {Float.round(ms, 1), pending}
    end
  end

  defp line(state, time, text) do
    AppsignalTest.Chaos.LogHandler.write(state.device, state.lines, state.started, time, text)
    state
  end

  @doc false
  def max_lines, do: @max_lines
end

defmodule AppsignalTest.Chaos.LogHandler do
  @moduledoc """
  A `:logger` handler that writes each event to the chaos recorder's log file,
  on one line.
  """

  @formatter %{single_line: true, template: [:level, ": ", :msg], max_size: 2_000}

  def log(event, %{config: %{device: device, lines: lines, started: started}}) do
    text = event |> :logger_formatter.format(@formatter) |> IO.chardata_to_string()
    write(device, lines, started, System.monotonic_time(), text)
  end

  @doc false
  def write(device, lines, started, time, text) do
    :counters.add(lines, 1, 1)

    if :counters.get(lines, 1) <= AppsignalTest.Chaos.Recorder.max_lines() do
      ms = System.convert_time_unit(time - started, :native, :millisecond)
      IO.write(device, "#{ms} #{String.replace(text, "\n", " ")}\n")
    end

    :ok
  catch
    _kind, _reason -> :ok
  end
end
