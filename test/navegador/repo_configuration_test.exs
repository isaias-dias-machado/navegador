defmodule Navegador.RepoConfigurationTest do
  use Navegador.DataCase, async: false

  alias Ecto.Adapters.SQL

  test "SQLite uses write-ahead logging" do
    result = SQL.query!(Navegador.Repo, "PRAGMA journal_mode", [])

    assert result.rows == [["wal"]]
  end
end
