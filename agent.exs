# DO NOT EDIT
# This is a generated file by the `rake publish` family of tasks in the
# appsignal-agent repository.
# Modifications to this file will be overwritten with the next agent release.

defmodule Appsignal.Agent do
  def version, do: "0.37.7"

  def mirrors do
    [
      "https://d135dj0rjqvssy.cloudfront.net",
      "https://appsignal-agent-releases.global.ssl.fastly.net",
    ]
  end

  def triples do
    %{
      "x86_64-darwin" => %{
        checksum: "ac8ea052e6263e1944d3ef864564de822edcf6a9705580cf8cefc5094a15cb59",
        filename: "appsignal-x86_64-darwin-all-static.tar.gz"
      },
      "universal-darwin" => %{
        checksum: "ac8ea052e6263e1944d3ef864564de822edcf6a9705580cf8cefc5094a15cb59",
        filename: "appsignal-x86_64-darwin-all-static.tar.gz"
      },
      "aarch64-darwin" => %{
        checksum: "f29c12c3138fe4e283f9d937b0aadc2a059ebcb6209605c5f27620ed2a144051",
        filename: "appsignal-aarch64-darwin-all-static.tar.gz"
      },
      "arm64-darwin" => %{
        checksum: "f29c12c3138fe4e283f9d937b0aadc2a059ebcb6209605c5f27620ed2a144051",
        filename: "appsignal-aarch64-darwin-all-static.tar.gz"
      },
      "arm-darwin" => %{
        checksum: "f29c12c3138fe4e283f9d937b0aadc2a059ebcb6209605c5f27620ed2a144051",
        filename: "appsignal-aarch64-darwin-all-static.tar.gz"
      },
      "aarch64-linux" => %{
        checksum: "a28a2d5eec9d9786b2401f071a4e997288e86765a4a454a4ce554bd3f39fb968",
        filename: "appsignal-aarch64-linux-all-static.tar.gz"
      },
      "i686-linux" => %{
        checksum: "7550564462dc80783536ec3ed4085eb83f8dfbe781daf21426153495cc8edda0",
        filename: "appsignal-i686-linux-all-static.tar.gz"
      },
      "x86-linux" => %{
        checksum: "7550564462dc80783536ec3ed4085eb83f8dfbe781daf21426153495cc8edda0",
        filename: "appsignal-i686-linux-all-static.tar.gz"
      },
      "x86_64-linux" => %{
        checksum: "46c28116d6cc3029cd6e12ae283ed24ed69cb3c72bb0b9f760bf10db9c846809",
        filename: "appsignal-x86_64-linux-all-static.tar.gz"
      },
      "x86_64-linux-musl" => %{
        checksum: "8345d4f2e6e623a55fb203d7b84b66d6edba04c95de9bd18fb041838d612d2b6",
        filename: "appsignal-x86_64-linux-musl-all-static.tar.gz"
      },
      "aarch64-linux-musl" => %{
        checksum: "0a5759c3cd1e0e52646373d7d0d0d4b98a98fc58f4d84840dc0f0f305bae194d",
        filename: "appsignal-aarch64-linux-musl-all-static.tar.gz"
      },
      "x86_64-freebsd" => %{
        checksum: "85eb3d3b09959bd1d5ae4b08bada0a06016291c1c90cdf49c1669406eaacbe4f",
        filename: "appsignal-x86_64-freebsd-all-static.tar.gz"
      },
      "amd64-freebsd" => %{
        checksum: "85eb3d3b09959bd1d5ae4b08bada0a06016291c1c90cdf49c1669406eaacbe4f",
        filename: "appsignal-x86_64-freebsd-all-static.tar.gz"
      },
    }
  end
end
