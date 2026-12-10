defmodule AppsignalTest.Integration.Release.AgentTest do
  use ExUnit.Case
  alias AppsignalTest.Release

  @moduletag :release

  setup_all do
    %{path: Release.build()}
  end

  test "boots in agent mode without a collector endpoint and stops", %{path: path} do
    {port, output} = Release.start(path)
    assert output =~ "mode: agent"
    assert output =~ "sdk: stopped"

    {output, status, time} = Release.stop(port)
    assert status == 0, output
    assert time < 4_000
  end
end
