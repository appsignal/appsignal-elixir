defmodule AppsignalTest.AgentMode do
  @moduledoc """
  Runs a test with AppSignal sending its data to the agent, through
  `Appsignal.Test.Nif`, which records the metrics it receives.
  """

  @doc """
  Sends AppSignal's data to the agent, and has `Appsignal.Test.Nif` record the
  metric calls from here on.
  """
  def start do
    if Process.whereis(Appsignal.Test.Nif) do
      Appsignal.Test.Nif.clear_metrics()
    else
      ExUnit.Callbacks.start_supervised!(Appsignal.Test.Nif)
    end

    :agent = Appsignal.OpenTelemetry.restart(%{})
    :ok
  end
end
