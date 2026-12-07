#!/usr/bin/env python3
"""Stage checksum-pinned real CLM forcing for the native relaxation run."""

import argparse
import hashlib
import json
import os

import netCDF4
import numpy as np


SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
INTERVAL_SECONDS = 1800
RECORDS_PER_DAY = 48
DAYS = 365
LAYERS = 20
LAYER_THICKNESS_M = np.asarray(
    [0.02, 0.04, 0.06, 0.08, 0.12, 0.16, 0.20, 0.24, 0.28, 0.32,
     0.36, 0.40, 0.44, 0.54, 0.64, 0.74, 0.84, 0.94, 1.04, 1.14],
    dtype=np.float64,
)
SCHEMA = "climaland-casa-clm5bgc-native-forcing-cycle-v2"
SITE_SCHEMA = "climaland-casa-clm5bgc-native-site-forcing-v2"
PRECIPITATION_SIGN_POLICY = {
    "schema": "climaland-casa-clm5bgc-precipitation-sign-v1",
    "conversion_location": "stage_native_forcing.write_site",
    "conversion_count": 1,
    "source_variables": ["RAIN", "SNOW"],
    "source_units": "mm s-1",
    "source_sign_convention": "nonnegative_downward",
    "native_variables": [
        "liquid_precipitation_m_s",
        "snow_precipitation_m_s",
    ],
    "native_units": "m s-1",
    "native_sign_convention": "negative_downward_into_soil",
    "formula": "native=-source*1e-3",
    "zero_normalization": "positive_zero",
}
ANNUAL_SCHEMA = "climaland-casa-clm5bgc-hybrid-annual-input-v1"
CLM_POOLS = (
    "litr1c_vr",
    "litr2c_vr",
    "litr3c_vr",
    "cwdc_vr",
    "soil1c_vr",
    "soil2c_vr",
    "soil3c_vr",
)
BEDROCK_LAYER = {
    "temperate_freezethaw": 20,
    "semiarid_drydown": 20,
    "wet_tropical": 20,
    "boreal_permafrost": 9,
}


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def checked_file(path, expected, label):
    if not os.path.isfile(path):
        raise ValueError(f"{label} is missing: {path}")
    actual = sha256(path)
    if actual != expected.lower():
        raise ValueError(f"{label} checksum mismatch: {path}")
    return os.path.abspath(path)


def load_json(path):
    with open(path, encoding="utf-8") as stream:
        return json.load(stream)


def write_json(path, value):
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="ascii", newline="\n") as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write("\n")
    os.replace(temporary, path)


def publish_forcing_output(staging, output):
    staging = os.path.abspath(staging)
    output = os.path.abspath(output)
    if not os.path.isdir(staging) or os.path.exists(output):
        raise ValueError("native forcing staging paths changed")
    manifest_path = os.path.join(staging, "native_forcing_cycle_manifest.json")
    manifest = load_json(manifest_path)
    if manifest.get("schema") != SCHEMA or tuple(manifest.get("site_order", ())) != SITES:
        raise ValueError("native forcing staging manifest changed")
    records = manifest.get("site_forcing", ())
    if tuple(record.get("site") for record in records) != SITES:
        raise ValueError("native forcing staging site coverage changed")
    for record in records:
        relative = record.get("path", "")
        if os.path.basename(relative) != relative:
            raise ValueError("native forcing staging path escaped output")
        path = os.path.join(staging, relative)
        if not os.path.isfile(path) or sha256(path) != record.get("sha256"):
            raise ValueError("native forcing staging artifact changed")
    provider = manifest.get("site_provider", {})
    if not os.path.isfile(provider.get("path", "")) or sha256(
        provider["path"]
    ) != provider.get("sha256"):
        raise ValueError("native forcing staging provider changed")
    os.replace(staging, output)
    return os.path.join(output, "native_forcing_cycle_manifest.json")


def canonical_sha256(values):
    canonical = np.ascontiguousarray(values, dtype="<f8")
    return hashlib.sha256(canonical.tobytes()).hexdigest()


def native_precipitation(values, source):
    raw = np.asarray(values, dtype=np.float64)
    if not np.all(np.isfinite(raw)):
        raise ValueError(f"{source} contains nonfinite values")
    if np.any(raw < 0):
        raise ValueError(f"{source} contains negative values")
    converted = -raw * 1e-3
    converted[raw == 0] = 0.0
    return converted


def precipitation_receipt(scalars):
    variables = {}
    for source in ("RAIN", "SNOW"):
        raw = np.asarray(scalars[source], dtype=np.float64)
        native = native_precipitation(raw, source)
        relation = native - np.where(raw == 0, 0.0, -raw * 1e-3)
        variables[source] = {
            "raw_canonical_sha256": canonical_sha256(raw),
            "native_canonical_sha256": canonical_sha256(native),
            "raw_min": float(np.min(raw)),
            "raw_max": float(np.max(raw)),
            "native_min": float(np.min(native)),
            "native_max": float(np.max(native)),
            "maximum_relation_error": float(np.max(np.abs(relation))),
        }
    return {"policy": PRECIPITATION_SIGN_POLICY, "variable": variables}


def precipitation_manifest_receipt(receipts):
    records = []
    for site in SITES:
        conversion = receipts[site]
        if conversion["policy"] != PRECIPITATION_SIGN_POLICY:
            raise ValueError(f"{site} precipitation sign policy changed")
        records.append({"site": site, "conversion": conversion})
    return {"policy": PRECIPITATION_SIGN_POLICY, "site": records}


def forcing_source_evidence(source_history, conversion_receipts):
    if any(not isinstance(source_history[site], list) for site in SITES):
        raise ValueError("source history must remain a per-site file list")
    return {
        "source_history": source_history,
        "precipitation_sign_conversion": precipitation_manifest_receipt(
            conversion_receipts
        ),
    }


def natural_column(dataset):
    if len(dataset.dimensions["column"]) != 1:
        raise ValueError("reduced history file does not have exactly one column")
    landunit = np.asarray(dataset.variables["cols1d_itype_lunit"][:])
    matches = np.flatnonzero(landunit == 1)
    if len(matches) != 1:
        raise ValueError("history file does not have exactly one natural landunit column")
    return int(matches[0])


def canonical(variable, dimensions):
    actual = tuple(variable.dimensions)
    if set(actual) != set(dimensions) or len(actual) != len(dimensions):
        raise ValueError(
            f"{variable.name} dimensions are {actual}; expected {dimensions}"
        )
    data = np.asarray(variable[:], dtype=np.float64)
    return np.transpose(data, tuple(actual.index(name) for name in dimensions))


def scalar_time(dataset, name, column):
    variable = dataset.variables[name]
    if set(variable.dimensions) == {"time", "column"}:
        return canonical(variable, ("time", "column"))[:, column]
    if set(variable.dimensions) == {"time", "lat", "lon"}:
        return canonical(variable, ("time", "lat", "lon"))[:, 0, 0]
    raise ValueError(f"unsupported dimensions for {name}: {variable.dimensions}")


def layer_time(dataset, name, layer_dimension, column):
    values = canonical(
        dataset.variables[name], ("time", layer_dimension, "column")
    )
    return values[:, :LAYERS, column]


def validate_annual_source(root):
    root = os.path.realpath(root)
    manifest_path = os.path.join(root, "annual_manifest.json")
    manifest = load_json(manifest_path)
    expected = {
        "schema": ANNUAL_SCHEMA,
        "calendar": "365_day",
        "interval_seconds": INTERVAL_SECONDS,
        "day_count": DAYS,
        "record_count": DAYS * RECORDS_PER_DAY,
        "records_per_day": RECORDS_PER_DAY,
        "site_order": list(SITES),
    }
    for name, value in expected.items():
        if manifest.get(name) != value:
            raise ValueError(f"annual CLM manifest has invalid {name}")
    entries = manifest.get("history_files", [])
    if len(entries) != len(SITES) * DAYS:
        raise ValueError("annual CLM manifest does not list 1,460 histories")
    records = {}
    for entry in entries:
        key = (entry.get("site"), entry.get("day_index"))
        if key[0] not in SITES or key[1] not in range(DAYS) or key in records:
            raise ValueError("annual CLM manifest has invalid or duplicate coverage")
        for name, value in (
            ("record_count", RECORDS_PER_DAY),
            ("layer_count", LAYERS),
            ("column_count", 1),
        ):
            if entry.get(name) != value:
                raise ValueError(f"annual history has invalid {name}")
        relative = str(entry.get("path", ""))
        if os.path.isabs(relative):
            raise ValueError("annual history path must be relative to its bundle")
        path = os.path.realpath(os.path.join(root, relative))
        if os.path.commonpath((root, path)) != root:
            raise ValueError("annual history path escapes its bundle")
        checksum = str(entry.get("sha256", "")).lower()
        if len(checksum) != 64 or any(
            character not in "0123456789abcdef" for character in checksum
        ):
            raise ValueError("annual history has an invalid SHA-256")
        records[key] = {"path": path, "sha256": checksum}
    expected_coverage = {(site, day) for site in SITES for day in range(DAYS)}
    if set(records) != expected_coverage:
        raise ValueError("annual CLM manifest coverage is incomplete")
    return manifest_path, records


def read_site_history(records, site, sand_fraction):
    total_records = DAYS * RECORDS_PER_DAY
    scalar_names = ("RAIN", "SNOW", "TBOT", "WIND", "QBOT", "PBOT", "FSDS", "FLDS")
    scalars = {name: np.empty(total_records, dtype=np.float64) for name in scalar_names}
    layers = {
        "fpi": np.empty((total_records, LAYERS), dtype=np.float64),
        "anoxia": np.empty((total_records, LAYERS), dtype=np.float64),
        "sand_fraction_percent": np.repeat(sand_fraction[None, :], total_records, axis=0),
    }
    sources = []
    expected_nstep = None
    for day in range(DAYS):
        record = records[(site, day)]
        path = record["path"]
        expected = record["sha256"]
        checked_file(path, expected, f"{site} day {day} history")
        destination = slice(day * RECORDS_PER_DAY, (day + 1) * RECORDS_PER_DAY)
        with netCDF4.Dataset(path) as dataset:
            column = natural_column(dataset)
            nstep = np.asarray(dataset.variables["nstep"][:], dtype=np.int64)
            if len(nstep) != RECORDS_PER_DAY or not np.all(np.diff(nstep) == 1):
                raise ValueError(f"{site} day {day} has incomplete half-hour chronology")
            if expected_nstep is not None and int(nstep[0]) != expected_nstep:
                raise ValueError(f"{site} day {day} is not contiguous")
            expected_nstep = int(nstep[-1]) + 1
            for name in scalar_names:
                scalars[name][destination] = scalar_time(dataset, name, column)
            layers["fpi"][destination, :] = layer_time(
                dataset, "FPI_vr", "levdcmp", column
            )
            layers["anoxia"][destination, :] = layer_time(
                dataset, "O_SCALAR", "levsoi", column
            )
        sources.append({"path": path, "sha256": expected})
    if not all(np.all(np.isfinite(value)) for value in (*scalars.values(), *layers.values())):
        raise ValueError(f"{site} forcing contains non-finite values")
    if np.min(scalars["RAIN"]) < 0 or np.min(scalars["SNOW"]) < 0:
        raise ValueError(f"{site} precipitation contains negative values")
    for name in ("fpi", "anoxia"):
        if np.min(layers[name]) < 0 or np.max(layers[name]) > 1:
            raise ValueError(f"{site} {name} leaves [0, 1]")
    return scalars, layers, sources


def restart_column(dataset, site_record):
    i = int(site_record["i"]) + 1
    j = int(site_record["j"]) + 1
    ix = np.asarray(dataset.variables["cols1d_ixy"][:], dtype=np.int64)
    jy = np.asarray(dataset.variables["cols1d_jxy"][:], dtype=np.int64)
    landunit = np.asarray(dataset.variables["cols1d_ityplun"][:], dtype=np.int64)
    column_type = np.asarray(dataset.variables["cols1d_ityp"][:], dtype=np.int64)
    matches = np.flatnonzero(
        (ix == i) & (jy == j) & (landunit == 1) & (column_type == 1)
    )
    if len(matches) != 1:
        raise ValueError("CLM restart does not contain exactly one requested natural column")
    return int(matches[0])


def remap_surface_texture(values):
    input_centers = 0.025 * (np.exp(0.5 * (np.arange(len(values)) + 0.5)) - 1.0)
    input_interfaces = np.empty(len(values) + 1, dtype=np.float64)
    input_interfaces[0] = 0.0
    input_interfaces[1:-1] = 0.5 * (input_centers[:-1] + input_centers[1:])
    input_interfaces[-1] = input_centers[-1] + 0.5 * (input_centers[-1] - input_centers[-2])
    target_interfaces = np.cumsum(LAYER_THICKNESS_M)
    indices = np.searchsorted(input_interfaces[1:], target_interfaces, side="right")
    indices = np.minimum(indices, len(values) - 1)
    indices[0] = 0
    return values[indices]


def read_site_surface(surface_dataset, sites):
    sand_result = {}
    location_result = {}
    with netCDF4.Dataset(surface_dataset) as dataset:
        sand = canonical(dataset.variables["PCT_SAND"], ("nlevsoi", "lsmlat", "lsmlon"))
        latitude = canonical(dataset.variables["LATIXY"], ("lsmlat", "lsmlon"))
        longitude = canonical(dataset.variables["LONGXY"], ("lsmlat", "lsmlon"))
        for site in SITES:
            record = sites["sites"][site]
            j = int(record["j"])
            i = int(record["i"])
            source_values = sand[:, j, i]
            values = remap_surface_texture(source_values)
            if not np.all(np.isfinite(values)) or np.min(values) < 0 or np.max(values) > 100:
                raise ValueError(f"{site} surface-dataset sand fraction is invalid")
            site_latitude = float(latitude[j, i])
            site_longitude = float(longitude[j, i])
            if (
                not np.isfinite(site_latitude)
                or not -90 <= site_latitude <= 90
                or not np.isfinite(site_longitude)
                or not 0 <= site_longitude < 360
            ):
                raise ValueError(f"{site} surface-dataset geolocation is invalid")
            sand_result[site] = values
            location_result[site] = {
                "latitude_degrees_north": site_latitude,
                "longitude_degrees_east": site_longitude,
            }
    return sand_result, location_result


def read_initial_state(restart, sites):
    result = {}
    with netCDF4.Dataset(restart) as dataset:
        for site in SITES:
            column = restart_column(dataset, sites["sites"][site])
            pools = np.stack(
                [np.asarray(dataset.variables[name][column, :LAYERS]) for name in CLM_POOLS]
            ) / 1000.0
            temperature = np.asarray(dataset.variables["T_SOISNO"][column, -25:-5])
            liquid = np.asarray(dataset.variables["H2OSOI_LIQ"][column, -25:-5])
            ice = np.asarray(dataset.variables["H2OSOI_ICE"][column, -25:-5])
            result[site] = {
                "pools": pools,
                "temperature": temperature,
                "liquid_water_kg_m2": liquid,
                "ice_water_kg_m2": ice,
                "current_year_maximum_active_layer_depth_m": float(
                    dataset.variables["altmax"][column]
                ),
                "previous_year_maximum_active_layer_depth_m": float(
                    dataset.variables["altmax_lastyear"][column]
                ),
            }
    return result


def write_site(path, site, scalars, layers, initial, location):
    receipt = precipitation_receipt(scalars)
    temporary = path + ".tmp"
    with netCDF4.Dataset(temporary, "w", format="NETCDF4") as dataset:
        dataset.setncattr("schema", SITE_SCHEMA)
        dataset.setncattr("site", site)
        dataset.setncattr("calendar", "365_day")
        dataset.setncattr("interval_seconds", INTERVAL_SECONDS)
        dataset.setncattr(
            "precipitation_sign_policy",
            json.dumps(PRECIPITATION_SIGN_POLICY, sort_keys=True),
        )
        dataset.setncattr("bedrock_layer", BEDROCK_LAYER[site])
        dataset.setncattr(
            "latitude_degrees_north", location["latitude_degrees_north"]
        )
        dataset.setncattr(
            "longitude_degrees_east", location["longitude_degrees_east"]
        )
        dataset.createDimension("time", DAYS * RECORDS_PER_DAY)
        dataset.createDimension("layer", LAYERS)
        dataset.createDimension("pool", len(CLM_POOLS))
        time = dataset.createVariable("time_seconds", "i8", ("time",))
        time[:] = np.arange(1, DAYS * RECORDS_PER_DAY + 1) * INTERVAL_SECONDS
        for source, target in (
            ("RAIN", "liquid_precipitation_m_s"),
            ("SNOW", "snow_precipitation_m_s"),
        ):
            variable = dataset.createVariable(target, "f8", ("time",), zlib=True)
            variable.units = "m s-1"
            variable.source_variable = source
            variable.source_units = "mm s-1"
            variable.source_sign_convention = "nonnegative_downward"
            variable.native_sign_convention = "negative_downward_into_soil"
            variable.conversion_formula = "native=-source*1e-3"
            variable.zero_normalization = "positive_zero"
            variable[:] = native_precipitation(scalars[source], source)
        for source, target, units, scale in (
            ("TBOT", "air_temperature_K", "K", 1.0),
            ("WIND", "wind_speed_m_s", "m s-1", 1.0),
            ("QBOT", "specific_humidity", "kg kg-1", 1.0),
            ("PBOT", "surface_pressure_Pa", "Pa", 1.0),
            ("FSDS", "shortwave_down_W_m2", "W m-2", 1.0),
            ("FLDS", "longwave_down_W_m2", "W m-2", 1.0),
        ):
            variable = dataset.createVariable(target, "f8", ("time",), zlib=True)
            variable.units = units
            variable[:] = scalars[source] * scale
        for name, values in layers.items():
            variable = dataset.createVariable(name, "f8", ("time", "layer"), zlib=True)
            variable[:] = values
        for name, values in (
            ("initial_clm_pool_kgC_m3", initial["pools"]),
            ("initial_soil_temperature_K", initial["temperature"]),
            ("initial_liquid_water_kg_m2", initial["liquid_water_kg_m2"]),
            ("initial_ice_water_kg_m2", initial["ice_water_kg_m2"]),
        ):
            dimensions = ("pool", "layer") if values.ndim == 2 else ("layer",)
            variable = dataset.createVariable(name, "f8", dimensions)
            variable[:] = values
        dataset.setncattr(
            "initial_current_year_maximum_active_layer_depth_m",
            initial["current_year_maximum_active_layer_depth_m"],
        )
        dataset.setncattr(
            "initial_previous_year_maximum_active_layer_depth_m",
            initial["previous_year_maximum_active_layer_depth_m"],
        )
    os.replace(temporary, path)
    return receipt


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--annual-root", required=True)
    parser.add_argument("--clm-restart", required=True)
    parser.add_argument("--surface-dataset", required=True)
    parser.add_argument("--sites", required=True)
    parser.add_argument("--casa-litter-manifest", required=True)
    parser.add_argument("--site-provider", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    os.makedirs(args.output, exist_ok=True)
    provider = os.path.abspath(args.site_provider)
    if not os.path.isfile(provider):
        raise ValueError(f"native site provider is missing: {provider}")
    manifest_path, annual_records = validate_annual_source(args.annual_root)
    sites = load_json(args.sites)
    if tuple(sites.get("sites", {})) != SITES:
        raise ValueError("site metadata is not in canonical four-site order")
    restart_sha = sha256(args.clm_restart)
    casa_litter_sha = sha256(args.casa_litter_manifest)
    surface_sha = sha256(args.surface_dataset)
    sand, locations = read_site_surface(args.surface_dataset, sites)
    initial = read_initial_state(args.clm_restart, sites)
    records = []
    source_records = {}
    conversion_receipts = {}
    for site in SITES:
        scalars, layers, sources = read_site_history(annual_records, site, sand[site])
        path = os.path.join(args.output, f"{site}.nc")
        conversion = write_site(
            path,
            site,
            scalars,
            layers,
            initial[site],
            locations[site],
        )
        records.append({"site": site, "path": os.path.basename(path), "sha256": sha256(path)})
        source_records[site] = sources
        conversion_receipts[site] = conversion
    output_manifest = {
        "schema": SCHEMA,
        "calendar": "365_day",
        "day_count": DAYS,
        "interval_seconds": INTERVAL_SECONDS,
        "record_count": DAYS * RECORDS_PER_DAY,
        "site_order": list(SITES),
        "site_provider": {"path": provider, "sha256": sha256(provider)},
        "casa_litter_manifest": {"path": os.path.abspath(args.casa_litter_manifest), "sha256": casa_litter_sha},
        "site_forcing": records,
        "source_annual_manifest": {"path": manifest_path, "sha256": sha256(manifest_path)},
        "source_clm_restart": {"path": os.path.abspath(args.clm_restart), "sha256": restart_sha},
        "source_surface_dataset": {"path": os.path.abspath(args.surface_dataset), "sha256": surface_sha},
        "source_sites": {"path": os.path.abspath(args.sites), "sha256": sha256(args.sites)},
        **forcing_source_evidence(source_records, conversion_receipts),
    }
    destination = os.path.join(args.output, "native_forcing_cycle_manifest.json")
    write_json(destination, output_manifest)
    print(destination)


if __name__ == "__main__":
    main()
