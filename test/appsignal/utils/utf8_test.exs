defmodule Appsignal.Utils.UTF8Test do
  use ExUnit.Case, async: true
  alias Appsignal.Utils.UTF8

  test "returns valid UTF-8 as it is" do
    assert UTF8.replace_invalid("") == ""
    assert UTF8.replace_invalid("café ✓") == "café ✓"
  end

  test "replaces each invalid sequence with the replacement character" do
    assert UTF8.replace_invalid(<<"caf", 0xE9>>) == "caf�"
    assert UTF8.replace_invalid(<<0xFF, "a", 0xFE, 0xFD, "b">>) == "�a�b"
  end

  test "replaces a truncated multi-byte character" do
    assert UTF8.replace_invalid(<<"a", 0xE2, 0x9C>>) == "a�"
  end
end
