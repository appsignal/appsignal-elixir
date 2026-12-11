defmodule Appsignal.Logs do
  @moduledoc false

  @callback log(
              level :: Appsignal.Logger.log_level(),
              group :: String.t(),
              message :: String.t(),
              metadata :: map(),
              format :: Appsignal.Logger.format()
            ) :: :ok
end
