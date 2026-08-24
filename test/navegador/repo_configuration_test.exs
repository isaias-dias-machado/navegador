defmodule Navegador.RepoConfigurationTest do
  use Navegador.DataCase, async: false

  test "SQLite uses write-ahead logging" do
    result = Ecto.Adapters.SQL.query!(Navegador.Repo, "PRAGMA journal_mode", [])

    assert result.rows == [["wal"]]
  end
end
