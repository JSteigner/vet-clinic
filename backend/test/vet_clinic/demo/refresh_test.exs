defmodule VetClinic.Demo.RefreshTest do
  # Demo.refresh/0's tests, apart from demo_test.exs because they can't be
  # async: the refresh truncates tables, which waits for every other open
  # transaction on them.
  use VetClinic.DataCase, async: false

  alias VetClinic.{Clinic, Demo}
  alias VetClinic.Owners.Owner

  test "loads the demo data into an empty database" do
    assert Demo.refresh() == {:ok, :refreshed}
    assert length(Clinic.list_owners()) == 4
  end

  test "leaves today's data alone, visitors' changes included" do
    {:ok, :refreshed} = Demo.refresh()
    added = owner_fixture()

    assert Demo.refresh() == {:ok, :current}
    assert Clinic.get_owner(added.id)
  end

  test "replaces an earlier day's data, visitors' changes included" do
    {:ok, :refreshed} = Demo.refresh()
    age_demo_data()
    appointment_fixture()

    assert Demo.refresh() == {:ok, :refreshed}

    assert Enum.map(Clinic.list_owners(), & &1.name) ==
             ["James Carter", "Maria Lopez", "Priya Shah", "Tom Becker"]

    assert length(Clinic.list_vets()) == 3
    assert length(Clinic.list_daily_clinic_appointments(Clinic.today())) == 6
  end

  test "gives the records the same IDs every time, so shared links keep working" do
    {:ok, :refreshed} = Demo.refresh()
    ids = owner_ids_by_name()
    age_demo_data()

    {:ok, :refreshed} = Demo.refresh()

    assert owner_ids_by_name() == ids
  end

  # Two days, so it's an earlier clinic day whatever the time is now.
  defp age_demo_data do
    Repo.update_all(Owner, set: [inserted_at: from_now(-2, :day)])
  end

  defp owner_ids_by_name do
    Map.new(Clinic.list_owners(), &{&1.name, &1.id})
  end
end
