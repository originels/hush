# The streets of the map

The streets, the buildings and the addresses Hush shows under the places of a project, when one asks for them.

They are in the [releases](https://github.com/originels/hush/releases) whose name starts with « map »: `map-streets-…`,
`map-buildings-…` and `map-addresses-…`, with the day they come from. Each file holds neighbouring zones of about 100 km
of a country (`pt-15-12.streets`). In the release `map-lists`, `zones.json` says where the streets of each zone are,
`buildings.json` its buildings, and `addresses.json` the numbers of its houses, where the country publishes them. Hush only
asks for the small pieces in sight, and keeps nothing.

A zone on a border is with the country that has most of it.

## Making them

The workflow « Streets » cuts them out of a daily map of [Protomaps](https://maps.protomaps.com/builds): give it what to
cut, the day of the map (or of the release of [Overture Maps](https://docs.overturemaps.org/guides/addresses/), for the
addresses), and the countries (nothing for all). `plan.py` shares the work, [hush-streets](../core/crates/hush-streets) does
it (with `doors.py` for the addresses), `merge.py` updates the list.

These releases are never the latest one: that is always a version of Hush, which the downloads and the updates look for.

## Licences

The streets and the buildings: © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors, under the
[Open Database License](https://opendatacommons.org/licenses/odbl/1-0/). Whoever shows them says so. Tiles by
[Protomaps](https://protomaps.com).

The addresses: from the lists many countries publish, each with its licence, gathered by
[OpenAddresses](https://openaddresses.io) and [Overture Maps](https://overturemaps.org). They are all in
[ADDRESSES.md](ADDRESSES.md). Here they were put in a smaller form, with nothing but the street, the town, the number and
the place.
