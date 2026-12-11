defmodule Appsignal.Logs.OpenTelemetry do
  @moduledoc false
  @behaviour Appsignal.Logs

  use GenServer

  alias Appsignal.{Config, IntegrationLogger}
  alias Appsignal.OpenTelemetry.Attributes
  alias Appsignal.Utils.UTF8

  @opentelemetry [:otel_ctx, :otel_otlp_common, :otel_span, :otel_tracer]
  @compile {:no_warn_undefined, Enum.reject(@opentelemetry, &Code.ensure_loaded?/1)}

  @exporter {__MODULE__, :exporter}
  @dropped {__MODULE__, :dropped}
  @records __MODULE__.Records

  @delay 1_000
  @batch_size 512
  @max_records 2_048

  @impl Appsignal.Logs
  def log(level, group, message, metadata, format) do
    if Config.active?() do
      level
      |> record(group, message, metadata, format)
      |> buffer()
    end

    :ok
  rescue
    # The table is gone while this process restarts, and once OpenTelemetry
    # stops.
    ArgumentError -> :ok
  end

  defp record(level, group, message, metadata, format) do
    time = System.os_time(:nanosecond)
    {number, text} = severity(level)

    attributes =
      Map.merge(
        Attributes.log(metadata),
        Attributes.log(%{"appsignal.group" => group, "appsignal.format" => format(format)})
      )

    Map.merge(
      %{
        time_unix_nano: time,
        observed_time_unix_nano: time,
        severity_number: number,
        severity_text: text,
        body: %{value: {:string_value, body(message)}},
        attributes: :otel_otlp_common.to_attributes(attributes),
        dropped_attributes_count: 0
      },
      span()
    )
  end

  defp severity(:debug), do: {:SEVERITY_NUMBER_DEBUG, "DEBUG"}
  defp severity(:info), do: {:SEVERITY_NUMBER_INFO, "INFO"}
  defp severity(:notice), do: {:SEVERITY_NUMBER_INFO2, "INFO2"}
  defp severity(:warn), do: {:SEVERITY_NUMBER_WARN, "WARN"}
  defp severity(:warning), do: {:SEVERITY_NUMBER_WARN, "WARN"}
  defp severity(:error), do: {:SEVERITY_NUMBER_ERROR, "ERROR"}
  defp severity(:critical), do: {:SEVERITY_NUMBER_ERROR2, "ERROR2"}
  defp severity(:alert), do: {:SEVERITY_NUMBER_ERROR3, "ERROR3"}
  defp severity(:emergency), do: {:SEVERITY_NUMBER_FATAL, "FATAL"}
  defp severity(_), do: {:SEVERITY_NUMBER_INFO, "INFO"}

  defp format(format) when format in [:plaintext, :logfmt, :json], do: Atom.to_string(format)
  defp format(_), do: "autodetect"

  defp body(message) when is_binary(message), do: UTF8.replace_invalid(message)
  defp body(message), do: inspect(message)

  defp span do
    span_ctx = :otel_tracer.current_span_ctx(:otel_ctx.get_current())

    if :otel_span.is_valid(span_ctx) do
      %{
        trace_id: <<:otel_span.trace_id(span_ctx)::128>>,
        span_id: <<:otel_span.span_id(span_ctx)::64>>
      }
    else
      %{}
    end
  end

  defp buffer(record) do
    case :ets.info(@records, :size) do
      :undefined ->
        :ok

      size when size >= @max_records ->
        :counters.add(:persistent_term.get(@dropped), 1, 1)

      size ->
        :ets.insert(@records, {:erlang.unique_integer([:monotonic]), record})
        if rem(size + 1, @batch_size) == 0, do: send_export()
        :ok
    end
  end

  defp send_export do
    case Process.whereis(__MODULE__) do
      nil -> :ok
      pid -> send(pid, :export)
    end
  end

  @doc """
  Sets the exporter the process sends the log records with when it starts: a
  module and the configuration its `init/1` takes. `init/1` returns `{:ok,
  state}` or `{:error, reason}`, `export(state, records)` exports a list of
  OTLP log records and returns `:ok` or `{:error, reason}`, and `stop(state)`
  frees the state.
  """
  @spec configure({module(), term()}) :: :ok
  def configure({_module, _config} = exporter) do
    :persistent_term.put(@exporter, exporter)
  end

  @doc "Exports the log records held so far."
  @spec flush() :: :ok
  def flush do
    GenServer.call(__MODULE__, :export, :infinity)
  catch
    :exit, _reason -> :ok
  end

  # Stopping exports the records held, which can take as long as a request's
  # timeout, and the supervisor kills a process that takes longer than this.
  def child_spec(_opts) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, []}, shutdown: 15_000}
  end

  @doc """
  Starts the process that sends the log records to the collector, or does not
  start when its exporter fails to start.
  """
  def start_link do
    GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  end

  @impl GenServer
  def init(nil) do
    case start_exporter() do
      {:ok, exporter} ->
        Process.flag(:trap_exit, true)
        # Every log call reads the table's size, which is slow on a table that
        # spreads its size over several counters, as ETS does by default for an
        # ordered_set with write_concurrency.
        :ets.new(@records, [
          :named_table,
          :public,
          :ordered_set,
          write_concurrency: true,
          decentralized_counters: false
        ])

        if :persistent_term.get(@dropped, nil) == nil do
          :persistent_term.put(@dropped, :counters.new(1, [:write_concurrency]))
        end

        {:ok, %{exporter: exporter, timer: schedule(nil)}}

      {:error, reason} ->
        IntegrationLogger.error(
          "AppSignal failed to start sending log lines to the collector: " <>
            "#{describe(reason)}. AppSignal drops the log lines it sends to the " <>
            "collector until it starts again.",
          stderr: true
        )

        :ignore
    end
  end

  defp start_exporter do
    {module, config} = :persistent_term.get(@exporter)

    case module.init(config) do
      {:ok, state} -> {:ok, {module, state}}
      {:error, reason} -> {:error, reason}
    end
  rescue
    exception -> {:error, exception}
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp describe(:invalid_endpoint) do
    "the `collector_endpoint` option is not a URL"
  end

  defp describe(%{__exception__: true} = exception), do: Exception.message(exception)
  defp describe(reason), do: inspect(reason)

  @impl GenServer
  def handle_info(:export, %{exporter: exporter, timer: timer} = state) do
    export(exporter)
    {:noreply, %{state | timer: schedule(timer)}}
  end

  def handle_info(_message, state) do
    {:noreply, state}
  end

  @impl GenServer
  def handle_call(:export, _from, %{exporter: exporter} = state) do
    export(exporter)
    {:reply, :ok, state}
  end

  @impl GenServer
  def terminate(_reason, %{exporter: {module, exporter_state} = exporter}) do
    export(exporter)
    module.stop(exporter_state)
  end

  defp schedule(timer) do
    if timer, do: Process.cancel_timer(timer)
    Process.send_after(self(), :export, @delay)
  end

  defp export(exporter) do
    report_dropped()
    export(exporter, :ets.last(@records))
  end

  defp export(_exporter, :"$end_of_table"), do: :ok

  defp export(exporter, last) do
    case take(@batch_size, last) do
      [] ->
        :ok

      records ->
        case send_records(exporter, records) do
          :ok ->
            export(exporter, last)

          {:error, reason} ->
            IntegrationLogger.warn(
              "AppSignal failed to send #{length(records)} log lines to the collector: " <>
                inspect(reason)
            )
        end
    end
  end

  defp send_records({module, state}, records) do
    module.export(state, records)
  rescue
    exception -> {:error, exception}
  catch
    kind, reason -> {:error, {kind, reason}}
  end

  defp take(count, last) do
    case :ets.select(
           @records,
           [{{:"$1", :"$2"}, [{:"=<", :"$1", last}], [{{:"$1", :"$2"}}]}],
           count
         ) do
      {entries, _continuation} ->
        Enum.map(entries, fn {key, record} ->
          :ets.delete(@records, key)
          record
        end)

      :"$end_of_table" ->
        []
    end
  end

  defp report_dropped do
    dropped = :persistent_term.get(@dropped)

    case :counters.get(dropped, 1) do
      0 ->
        :ok

      count ->
        :counters.sub(dropped, 1, count)

        IntegrationLogger.warn(
          "AppSignal dropped #{count} log lines, because more than #{@max_records} " <>
            "were waiting to be sent to the collector."
        )
    end
  end
end
