defmodule FakeInet do
  use TestAgent, %{gethostname_callers: []}

  def gethostname do
    if alive?() do
      caller = self()

      Agent.update(__MODULE__, fn state ->
        Map.update!(state, :gethostname_callers, &[caller | &1])
      end)
    end

    {:ok, ~c"Bobs-MBP.example.com"}
  end
end
