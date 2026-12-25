"""The doors of some files, for the tool that makes them: python3 doors.py <release of Overture> < files.txt | doors <folder> <date>

A line of files.txt is a file and its zones: « map-addresses-20261216/fr-16-11 129-88 130-88 ». The doors come from the addresses of
Overture Maps, which gathers the lists the countries publish. Needs duckdb.
"""

import sys

import duckdb

ALL = f"s3://overturemaps-us-west-2/release/{sys.argv[1]}/theme=addresses/type=address/*.parquet"
db = duckdb.connect()
db.execute("install httpfs; load httpfs; set s3_region='us-west-2'; set preserve_insertion_order=false; set parquet_metadata_cache=true")
clean = lambda what: f"trim(regexp_replace(coalesce({what}, ''), '\\s+', ' ', 'g'))"
lat = lambda y: f"degrees(atan(sinh(pi() * (1 - 2 * {y} / 256.0))))"
out = sys.stdout.buffer
for line in sys.stdin:
    name, *zones = line.split()
    zones = [tuple(map(int, z.split("-"))) for z in zones]
    west, east = min(z[0] for z in zones), max(z[0] for z in zones) + 1
    top, low = min(z[1] for z in zones), max(z[1] for z in zones) + 1
    # in Japan a block has no street: its quarter is one
    rows = db.execute(f"""
        with a as (
            select {clean("coalesce(street, address_levels[-1].value)")} street,
                {clean("coalesce(postal_city, case when street is null then address_levels[-2].value else address_levels[-1].value end)")} town,
                {clean("number")} number, (bbox.xmin + 180) / 360 * 4096 x, (1 - asinh(tan(radians(bbox.ymin))) / pi()) / 2 * 4096 y
            from read_parquet('{ALL}')
            where bbox.xmin >= {west / 256 * 360 - 180} and bbox.xmin < {east / 256 * 360 - 180}
                and bbox.ymin > (select {lat(low)}) and bbox.ymin <= (select {lat(top)})
        )
        select floor(x / 16)::int zx, floor(y / 16)::int zy, floor(x)::int tx, floor(y)::int ty, street, town, number,
            min(floor((x - floor(x)) * 4096)::int), min(floor((y - floor(y)) * 4096)::int)
        from a where street <> '' and length(street) < 200 and length(town) < 200 and length(number) < 40
            and (floor(x / 16)::int, floor(y / 16)::int) in ({", ".join(map(str, zones))})
        group by all order by zx, zy""")
    out.write(f"= {name}\n".encode())
    while some := rows.fetchmany(50_000):
        out.write("".join(f"{a}-{b}\t{c}-{d}\t{s}\t{t}\t{n}\t{x}\t{y}\n" for a, b, c, d, s, t, n, x, y in some).encode())
