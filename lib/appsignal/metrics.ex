defmodule Appsignal.Metrics do
  @moduledoc false

  @callback set_gauge(name :: String.t(), value :: float(), tags :: map()) :: :ok
  @callback increment_counter(name :: String.t(), count :: float(), tags :: map()) :: :ok
  @callback add_distribution_value(name :: String.t(), value :: float(), tags :: map()) :: :ok
end
