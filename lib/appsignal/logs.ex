defmodule Appsignal.Logs do
  @moduledoc false

  @callback log(
              level :: Appsignal.Logger.log_level(),
              group :: String.t(),
              message :: String.t(),
              metadata :: map(),
              format :: Appsignal.Logger.format()
            ) :: :ok

  @spec backend() :: module()
  def backend do
    case Appsignal.OpenTelemetry.mode() do
      :collector -> Appsignal.Logs.OpenTelemetry
      :agent -> Appsignal.Logs.Extension
    end
  end
end
