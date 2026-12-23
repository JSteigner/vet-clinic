defmodule VetClinic.DemoTest do
  use VetClinic.DataCase, async: true

  alias VetClinic.Appointments.Appointment
  alias VetClinic.{Clinic, Demo}

  describe "seed/0" do
    test "adds vets, and owners with two pets each" do
      assert {:ok, %{vets: 3, owners: 4, pets: 8, appointments: count}} = Demo.seed()

      assert Repo.aggregate(Appointment, :count) == count
      assert length(Clinic.list_vets()) == 3

      for owner <- Clinic.list_owners() do
        pets = Clinic.list_owner_pets(owner.id)
        assert length(pets) == 2
      end
    end

    test "places visits before, on and after today in the clinic's time zone" do
      {:ok, _counts} = Demo.seed()
      today = Clinic.today()

      days =
        Appointment
        |> Repo.all()
        |> Enum.map(fn appointment ->
          appointment.starts_at
          |> clinic_date()
          |> Date.diff(today)
        end)

      todays_schedule = Clinic.list_daily_clinic_appointments(today)

      assert Enum.min(days) < 0
      assert Enum.max(days) > 0
      assert length(todays_schedule) == Enum.count(days, &(&1 == 0))
    end

    test "gives visits every status, with history and upcoming ones" do
      {:ok, _counts} = Demo.seed()

      statuses =
        Appointment
        |> Repo.all()
        |> Enum.frequencies_by(& &1.status)

      assert statuses.completed > 1
      assert statuses.scheduled > 1
      assert statuses.checked_in >= 1
      assert statuses.cancelled >= 1
    end
  end

  describe "empty?/0" do
    test "is true with no owners or vets, and false once there's either" do
      assert Demo.empty?()

      vet_fixture()
      refute Demo.empty?()
    end
  end

  defp clinic_date(starts_at) do
    starts_at
    |> DateTime.shift_zone!(Clinic.clinic_time_zone())
    |> DateTime.to_date()
  end
end
