defmodule Appsignal.Metrics.OpenTelemetry do
  @moduledoc false
  @behaviour Appsignal.Metrics

  use GenServer
  require Record

  alias Appsignal.{Config, IntegrationLogger}
  alias Appsignal.OpenTelemetry.Attributes

  @opentelemetry [
    :opentelemetry,
    :otel_ctx,
    :otel_histogram,
    :otel_meter,
    :otel_meter_provider,
    :otel_updown_counter
  ]
  @compile {:no_warn_undefined, Enum.reject(@opentelemetry, &Code.ensure_loaded?/1)}

  @version Mix.Project.config()[:version]
  @meter {__MODULE__, :meter}
  @gauges __MODULE__.Gauges
  @conflicts __MODULE__.Conflicts

  # The instrument name syntax of OpenTelemetry. The SDK takes names as atoms.
  @instrument_name ~r/\A[A-Za-z][A-Za-z0-9_.\/-]{0,254}\z/

  # The `instrument` record of otel_metrics.hrl in
  # opentelemetry_api_experimental, which is optional, so it cannot be
  # extracted when this compiles.
  Record.defrecordp(:instrument, [
    :module,
    :meter,
    :name,
    :description,
    :kind,
    :unit,
    :temporality,
    :callback,
    :callback_args,
    :advisory_params
  ])

  @impl Appsignal.Metrics
  def set_gauge(name, value, tags) do
    measure(:observable_gauge, name, tags, fn _meter, name, attributes ->
      :ets.insert(@gauges, {{name, attributes}, value})
    end)
  end

  @impl Appsignal.Metrics
  def increment_counter(name, count, tags) do
    measure(:updown_counter, name, tags, fn meter, name, attributes ->
      :otel_updown_counter.add(:otel_ctx.get_current(), meter, name, count, attributes)
    end)
  end

  @impl Appsignal.Metrics
  def add_distribution_value(name, value, tags) do
    measure(:histogram, name, tags, fn meter, name, attributes ->
      :otel_histogram.record(:otel_ctx.get_current(), meter, name, value, attributes)
    end)
  end

  @doc "Exports the metrics held so far."
  @spec flush() :: :ok
  def flush do
    _ = :otel_meter_provider.force_flush()
    :ok
  catch
    :exit, _reason -> :ok
  end

  @doc false
  def observe_gauge(name) do
    gauges = :ets.match_object(@gauges, {{name, :_}, :_})
    Enum.each(gauges, &:ets.delete_object(@gauges, &1))
    for {{_name, attributes}, value} <- gauges, do: {value, attributes}
  rescue
    ArgumentError -> []
  end

  # The meter provider and the gauge table are gone while OpenTelemetry
  # restarts, and once it stops, which can happen between choosing this
  # backend and recording a measurement.
  defp measure(kind, name, tags, record) do
    with true <- Config.active?(),
         {_module, _meter} = meter <- :persistent_term.get(@meter, nil),
         {:ok, name} <- instrument(meter, kind, name) do
      record.(meter, name, Attributes.tags(tags))
    end

    :ok
  rescue
    ArgumentError -> :ok
  catch
    :exit, _reason -> :ok
  end

  defp instrument(meter, kind, name) when is_binary(name) do
    if name =~ @instrument_name do
      name = String.to_atom(name)

      case :otel_meter.lookup_instrument(meter, name) do
        :undefined -> create(meter, kind, name)
        instrument -> kind(instrument, kind, name)
      end
    else
      :error
    end
  end

  defp instrument(_meter, _kind, _name), do: :error

  # The meter provider ignores an instrument with a name it already has, which
  # another process can create between the lookup and this.
  defp create(meter, kind, name) do
    create_instrument(meter, kind, name)
    kind(:otel_meter.lookup_instrument(meter, name), kind, name)
  end

  defp kind(instrument(kind: kind), kind, name), do: {:ok, name}

  defp kind(instrument(kind: existing), kind, name) do
    if :ets.insert_new(@conflicts, {name}) do
      IntegrationLogger.warn(
        "The metric `#{name}` is already a #{metric(existing)} in collector mode, so " <>
          "AppSignal drops the #{metric(kind)} values sent with that name."
      )
    end

    :error
  end

  defp kind(_instrument, _kind, _name), do: :error

  defp metric(:observable_gauge), do: "gauge"
  defp metric(:updown_counter), do: "counter"
  defp metric(:histogram), do: "distribution"

  defp create_instrument(meter, :observable_gauge, name) do
    :otel_meter.create_observable_gauge(meter, name, &__MODULE__.observe_gauge/1, name, %{})
  end

  defp create_instrument(meter, :updown_counter, name) do
    :otel_meter.create_updown_counter(meter, name, %{})
  end

  defp create_instrument(meter, :histogram, name) do
    :otel_meter.create_histogram(meter, name, %{})
  end

  @doc """
  Starts the process that owns the table of the gauge values set since the
  last export, and that exports what the metrics SDK holds when it stops, as
  the metric reader drops it. It keeps the meter the metric functions record
  with, and does not start without a meter provider, as a meter fetched
  without one records nothing.
  """
  def start_link(_opts) do
    GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  end

  @impl GenServer
  def init(nil) do
    case Process.whereis(:otel_meter_provider_global) do
      nil ->
        :ignore

      _meter_provider ->
        Process.flag(:trap_exit, true)
        :ets.new(@gauges, [:named_table, :public, :ordered_set])
        :ets.new(@conflicts, [:named_table, :public, :set])
        scope = :opentelemetry.instrumentation_scope("appsignal-helpers", @version, :undefined)
        :persistent_term.put(@meter, :otel_meter_provider.get_meter(scope))
        {:ok, nil}
    end
  end

  @impl GenServer
  def terminate(_reason, nil), do: flush()
end
