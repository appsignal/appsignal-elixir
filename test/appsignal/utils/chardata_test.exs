defmodule Appsignal.Utils.ChardataTest do
  use ExUnit.Case, async: true

  import Appsignal.Utils.Chardata, only: [to_valid_string: 1]

  @replacement <<0xFFFD::utf8>>

  test "converts valid chardata like IO.chardata_to_string/1" do
    for chardata <- ["", "héllo", [], ~c"héllo", ["a", [?é, "b"] | "c"]] do
      assert to_valid_string(chardata) == IO.chardata_to_string(chardata)
    end
  end

  test "replaces a sequence of invalid bytes" do
    assert to_valid_string("a" <> <<0xFF, 0xFE>> <> "b") == "a" <> @replacement <> "b"
  end

  test "replaces an incomplete character at the end" do
    assert to_valid_string("a" <> <<0xC3>>) == "a" <> @replacement
  end

  test "keeps the valid parts of nested chardata" do
    assert to_valid_string(["é", [<<0xFF>>, ?é], ["b" | "c"]]) ==
             "é" <> @replacement <> "ébc"
  end

  test "keeps a character split over two binaries after an invalid byte" do
    assert to_valid_string([<<0xFF>>, "a", <<0xC3>>, <<0xA9>>]) == @replacement <> "aé"
  end

  test "replaces code points that are not valid" do
    assert to_valid_string([?a, 0xD800, ?b]) == "a" <> @replacement <> "b"
  end
end
