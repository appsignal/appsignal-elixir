defmodule Appsignal.OpenTelemetry.Exporter do
  @moduledoc false

  alias Appsignal.OpenTelemetry.Resource

  @doc """
  Starts an exporter that exports through the exporter `{module, config}`,
  with `attributes`, from `Appsignal.OpenTelemetry.Resource.build/1`, added to
  the resource the SDK detected.
  """
  def init({{module, config}, attributes}) do
    case module.init(config) do
      {:ok, state} -> {:ok, {module, state, attributes}}
      :ignore -> :ignore
    end
  end

  def export(data, resource, {module, state, attributes}) do
    module.export(data, Resource.merge(attributes, resource), state)
  end

  def shutdown({module, state, _attributes}) do
    module.shutdown(state)
  end
end
