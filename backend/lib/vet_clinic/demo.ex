defmodule VetClinic.Demo do
  @moduledoc """
  Demo data for the clinic: three vets, four owners with two pets each, and
  visits around today in the clinic's time zone, from completed ones weeks
  ago to scheduled ones a few days ahead. `priv/repo/seeds.exs` loads it in
  dev, and `VetClinic.Release.seed_demo/0` on a fresh production database.
  In demo mode, `VetClinic.Demo.Refresher` calls `refresh/0` every day.
  """

  alias Ecto.Changeset

  alias VetClinic.Appointments.Appointment
  alias VetClinic.Clinic
  alias VetClinic.Owners.Owner
  alias VetClinic.Repo
  alias VetClinic.Vets.Vet

  @type counts :: %{
          vets: non_neg_integer(),
          owners: non_neg_integer(),
          pets: non_neg_integer(),
          appointments: non_neg_integer()
        }

  @vets [
    %{name: "Dr. Elena Alvarez", email: "elena.alvarez@vetclinic.example"},
    %{name: "Dr. Daniel Kim", email: "daniel.kim@vetclinic.example"},
    %{name: "Dr. Ada Okafor", email: "ada.okafor@vetclinic.example"}
  ]

  @owners [
    %{name: "Maria Lopez", email: "maria.lopez@example.com", phone: "555-0101"},
    %{name: "James Carter", email: "james.carter@example.com", phone: "555-0102"},
    %{name: "Priya Shah", email: "priya.shah@example.com", phone: "555-0103"},
    %{name: "Tom Becker", email: "tom.becker@example.com", phone: "555-0104"}
  ]

  @pets [
    {"Maria Lopez",
     %{name: "Biscuit", species: :dog, breed: "Golden Retriever", birth_date: ~D[2019-04-12]}},
    {"Maria Lopez",
     %{name: "Mochi", species: :cat, breed: "Siamese", birth_date: ~D[2021-08-30]}},
    {"James Carter",
     %{name: "Rex", species: :dog, breed: "German Shepherd", birth_date: ~D[2017-01-05]}},
    {"James Carter",
     %{name: "Kiwi", species: :bird, breed: "Budgerigar", birth_date: ~D[2023-03-18]}},
    {"Priya Shah",
     %{name: "Luna", species: :cat, breed: "Maine Coon", birth_date: ~D[2020-11-02]}},
    {"Priya Shah",
     %{name: "Clover", species: :rabbit, breed: "Holland Lop", birth_date: ~D[2022-06-21]}},
    {"Tom Becker", %{name: "Duke", species: :dog, breed: "Beagle", birth_date: ~D[2015-09-14]}},
    {"Tom Becker",
     %{name: "Pickle", species: :other, breed: "Leopard Gecko", birth_date: ~D[2021-02-07]}}
  ]

  # {pet, vet, days from today, clinic time, reason, status}
  @appointments [
    {"Biscuit", "Dr. Elena Alvarez", -30, ~T[10:00:00], "Puppy-to-adult food check", :completed},
    {"Rex", "Dr. Daniel Kim", -21, ~T[14:30:00], "Hip X-rays", :completed},
    {"Luna", "Dr. Ada Okafor", -14, ~T[09:00:00], "Annual vaccines", :completed},
    {"Duke", "Dr. Elena Alvarez", -7, ~T[11:30:00], "Weight check", :completed},
    {"Clover", "Dr. Ada Okafor", -3, ~T[15:00:00], "Nail trim", :cancelled},
    {"Biscuit", "Dr. Elena Alvarez", 0, ~T[08:30:00], "Annual checkup and vaccines", :completed},
    {"Luna", "Dr. Daniel Kim", 0, ~T[09:30:00], "Dental cleaning", :checked_in},
    {"Rex", "Dr. Elena Alvarez", 0, ~T[11:00:00], "Limping on back left leg", :scheduled},
    {"Kiwi", "Dr. Ada Okafor", 0, ~T[13:30:00], "Beak and nail trim", :scheduled},
    {"Duke", "Dr. Daniel Kim", 0, ~T[15:00:00], "Senior wellness bloodwork", :scheduled},
    {"Mochi", "Dr. Elena Alvarez", 0, ~T[16:00:00], "Skin rash follow-up", :cancelled},
    {"Clover", "Dr. Ada Okafor", 1, ~T[10:00:00], "Spay consultation", :scheduled},
    {"Pickle", "Dr. Ada Okafor", 1, ~T[14:00:00], "Shedding problems", :scheduled},
    {"Biscuit", "Dr. Daniel Kim", 2, ~T[09:00:00], "Ear infection recheck", :scheduled}
  ]

  # Any fixed number: it names the lock that keeps two servers from
  # refreshing at once.
  @refresh_lock 7_306_001

  @doc """
  Inserts the demo data in one transaction, with visit times relative to
  today in the clinic's time zone. It adds to whatever is there, so check
  `empty?/0` first outside dev.
  """
  @spec seed() :: {:ok, counts()}
  def seed do
    Repo.transact(fn ->
      vets = insert_named(@vets, &Clinic.create_vet/1)
      owners = insert_named(@owners, &Clinic.create_owner/1)

      pets =
        @pets
        |> Enum.map(fn {owner_name, attrs} ->
          Map.put(attrs, :owner_id, Map.fetch!(owners, owner_name).id)
        end)
        |> insert_named(&Clinic.create_pet/1)

      Enum.each(@appointments, &insert_appointment(&1, pets, vets))

      {:ok,
       %{
         vets: map_size(vets),
         owners: map_size(owners),
         pets: map_size(pets),
         appointments: length(@appointments)
       }}
    end)
  end

  @doc """
  **Erases all clinic data** and loads the demo data again, unless it was
  already loaded today (in the clinic's time zone). It's for a public demo,
  where it keeps the schedule full and clears what visitors changed. Record
  IDs start over, so links to demo records keep working.

  It's one transaction: visitors see the old data or the new, and a failure
  changes nothing.
  """
  @spec refresh() :: {:ok, :refreshed | :current}
  def refresh do
    Repo.transact(fn ->
      _ = Repo.query!("SELECT pg_advisory_xact_lock($1)", [@refresh_lock])

      if loaded_today?() do
        {:ok, :current}
      else
        _ = Repo.query!("TRUNCATE appointments, pets, owners, vets RESTART IDENTITY")
        {:ok, _counts} = seed()
        {:ok, :refreshed}
      end
    end)
  end

  @doc "Whether the clinic has no owners and no vets yet."
  @spec empty?() :: boolean()
  def empty? do
    not Repo.exists?(Owner) and not Repo.exists?(Vet)
  end

  # The oldest owner dates the data: visitors can only add newer ones, and
  # deleting an owner archives it, so the row stays.
  defp loaded_today? do
    case Repo.aggregate(Owner, :min, :inserted_at) do
      nil -> false
      loaded_at -> clinic_date(loaded_at) == Clinic.today()
    end
  end

  defp clinic_date(datetime) do
    datetime
    |> DateTime.shift_zone!(Clinic.clinic_time_zone())
    |> DateTime.to_date()
  end

  defp insert_named(attrs_list, create) do
    Map.new(attrs_list, fn attrs ->
      {:ok, record} = create.(attrs)
      {record.name, record}
    end)
  end

  # Past and already-finished visits can't be booked through the API (it
  # only accepts future times), so these go in with a plain changeset.
  defp insert_appointment({pet_name, vet_name, days, time, reason, status}, pets, vets) do
    %Appointment{}
    |> Changeset.change(%{
      pet_id: Map.fetch!(pets, pet_name).id,
      vet_id: Map.fetch!(vets, vet_name).id,
      starts_at: clinic_time(days, time),
      reason: reason,
      status: status
    })
    |> Repo.insert!()
  end

  defp clinic_time(days_from_today, time) do
    Clinic.today()
    |> Date.add(days_from_today)
    |> DateTime.new!(time, Clinic.clinic_time_zone())
    |> DateTime.shift_zone!("Etc/UTC")
  end
end
