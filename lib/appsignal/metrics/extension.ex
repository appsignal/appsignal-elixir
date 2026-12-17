defmodule Appsignal.Metrics.Extension do
  @moduledoc false
  @behaviour Appsignal.Metrics

  alias Appsignal.Utils.DataEncoder

  @nif Application.compile_env(:appsignal, :appsignal_nif, Appsignal.Nif)

  @impl true
  def set_gauge(name, value, tags) do
    :ok = @nif.set_gauge(name, value, DataEncoder.encode(tags))
  end

  @impl true
  def increment_counter(name, count, tags) do
    :ok = @nif.increment_counter(name, count, DataEncoder.encode(tags))
  end

  @impl true
  def add_distribution_value(name, value, tags) do
    :ok = @nif.add_distribution_value(name, value, DataEncoder.encode(tags))
  end
end
