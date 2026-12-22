# Script for populating the database. You can run it as:
#
#     mix run priv/repo/seeds.exs
#
# It wipes existing clinic data first, so it can be re-run safely in dev.
# The data itself is VetClinic.Demo's, with visit times relative to "today"
# in the clinic's time zone. In production, use VetClinic.Release.seed_demo/0,
# which never wipes anything.

alias VetClinic.Appointments.Appointment
alias VetClinic.Demo
alias VetClinic.Owners.Owner
alias VetClinic.Pets.Pet
alias VetClinic.Repo
alias VetClinic.Vets.Vet

Repo.delete_all(Appointment)
Repo.delete_all(Pet)
Repo.delete_all(Owner)
Repo.delete_all(Vet)

{:ok, counts} = Demo.seed()

IO.puts(
  "Seeded #{counts.vets} vets, #{counts.owners} owners, #{counts.pets} pets, " <>
    "#{counts.appointments} appointments."
)
