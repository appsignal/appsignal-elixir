defmodule AppsignalTest.AgentMode do
  @moduledoc """
  Runs a test with AppSignal sending its data to the agent, through
  `Appsignal.FakeNif`, which records the metrics it receives.
  """

  @doc "Sends AppSignal's data to the agent."
  def start do
    unless Appsignal.FakeNif.alive?(), do: ExUnit.Callbacks.start_supervised!(Appsignal.FakeNif)
    :agent = Appsignal.OpenTelemetry.restart(%{})
    :ok
  end
end
