defmodule Appsignal.Metrics do
  @moduledoc false

  alias Appsignal.IntegrationLogger

  @callback set_gauge(name :: String.t(), value :: float(), tags :: map()) :: :ok
  @callback increment_counter(name :: String.t(), count :: float(), tags :: map()) :: :ok
  @callback add_distribution_value(name :: String.t(), value :: float(), tags :: map()) :: :ok

  @warned __MODULE__.Warned

  # The metric names that AppSignal's documentation asks for.
  @name ~r/\A[a-z][a-z0-9._]{0,239}\z/

  @docs "https://docs.appsignal.com/metrics/custom.html#metric-naming"

  def new do
    if :ets.whereis(@warned) == :undefined do
      :ets.new(@warned, [:named_table, :public, :set, read_concurrency: true])
    end
  end

  @spec backend() :: module()
  def backend do
    case Appsignal.OpenTelemetry.mode() do
      :collector -> Appsignal.Metrics.OpenTelemetry
      :agent -> Appsignal.Metrics.Extension
    end
  end

  @doc """
  Returns a metric name given as a string or as iodata as a string, and
  `:error` for any other term. Warns once for each name that is not a string
  or iodata, or that does not follow AppSignal's metric naming rules.
  """
  @spec name(term()) :: {:ok, String.t()} | :error
  def name(name) when is_binary(name) do
    if !(name =~ @name) do
      warn(
        name,
        "The metric name #{inspect(name)} does not follow AppSignal's metric naming " <>
          "rules, and may not be stored. Metric names are up to 240 lowercase letters, " <>
          "digits, dots and underscores, starting with a letter. See #{@docs}"
      )
    end

    {:ok, name}
  end

  def name(name) when is_list(name) do
    name(IO.iodata_to_binary(name))
  rescue
    ArgumentError -> not_a_string(name)
  end

  def name(name), do: not_a_string(name)

  defp not_a_string(name) do
    warn(
      name,
      "The metric name #{inspect(name)} is not a string, so AppSignal drops its values."
    )

    :error
  end

  defp warn(name, message) do
    if not :ets.member(@warned, name) and :ets.insert_new(@warned, {name}) do
      IntegrationLogger.warn(message)
    end
  rescue
    ArgumentError -> :ok
  end
end
