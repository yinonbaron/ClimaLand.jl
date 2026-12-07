#!/usr/bin/env python3
"""Reproducible repeated-year workflow for native CASA-CLM5BGC."""

import argparse
import hashlib
import json
import math
import os
import shutil
import subprocess
import sys

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10 and earlier
    import tomli as tomllib


SITES = (
    "temperate_freezethaw",
    "semiarid_drydown",
    "wet_tropical",
    "boreal_permafrost",
)
STOCKS = (
    "c_leaf",
    "c_wood",
    "c_fine_root",
    "c_labile",
    "c_litter_metabolic",
    "c_litter_cellulose",
    "c_litter_lignin",
    "c_cwd",
    "c_soil_active",
    "c_soil_slow",
    "c_soil_passive",
    "c_truncation",
)
DEPTH_POOLS = (
    "c_litter_metabolic",
    "c_litter_cellulose",
    "c_litter_lignin",
    "c_cwd",
    "c_soil_active",
    "c_soil_slow",
    "c_soil_passive",
    "c_truncation",
)
LITTER_INPUTS = (
    "c_litter_metabolic",
    "c_litter_cellulose",
    "c_litter_lignin",
    "c_cwd",
)
DECOMPOSITION_ENVIRONMENT = (
    "soil_temperature_K",
    "soil_water_potential_MPa",
    "temperature_factor",
    "water_factor",
    "depth_factor",
    "anoxia_factor",
    "fpi",
    "decomposition_rate_s_1",
)
FLUXES = (
    "gross_primary_productivity",
    "autotrophic_respiration",
    "labile_carbon_loss",
    "leaf_litter",
    "wood_litter",
    "fine_root_litter",
    "root_exudate",
    "heterotrophic_respiration",
)
BUDGETS = ("plant", "soil", "coupled")
MONTH_LENGTHS = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)
YEAR_SECONDS = 365 * 86400

CONFIG_SCHEMA = "climaland-casa-clm5bgc-relaxation-config-v1"
RESTART_SCHEMA = "climaland-casa-clm5bgc-native-restart-bundle-v1"
YEAR_SCHEMA = "climaland-casa-clm5bgc-native-year-v1"
DIAGNOSTIC_SCHEMA = "climaland-casa-clm5bgc-native-diagnostics-v1"
DRIFT_SCHEMA = "climaland-casa-clm5bgc-annual-drift-v1"
REPORT_SCHEMA = "climaland-casa-clm5bgc-relaxation-report-v1"
ANNUAL_SCHEMA = "climaland-casa-clm5bgc-hybrid-annual-v1"
FORCING_SCHEMA = "climaland-casa-clm5bgc-native-forcing-cycle-v1"
VERSIONED_FORCING_SCHEMA = "climaland-casa-clm5bgc-native-forcing-cycle-v2"
VERSIONED_RESTART_SCHEMA = "climaland-casa-clm5bgc-native-restart-bundle-v2"
PROVENANCE_SCHEMA = "climaland-casa-clm5bgc-native-runner-provenance-v2"
INITIALIZATION_RECEIPT_SCHEMA = (
    "climaland-casa-clm5bgc-native-initialization-receipt-v1"
)
INITIALIZATION_SITE_SCHEMA = "climaland-casa-clm5bgc-native-initialization-site-v1"
INITIALIZATION_POLICY = "exact-clm-phase-mass-native-parameter-relaxation-v1"
HYDROLOGY_INVARIANT_SCHEMA = (
    "climaland-casa-clm5bgc-per-step-hydrology-invariants-v1"
)
LOCAL_PHASE_CHANGE_SCHEMA = "climaland-casa-clm5bgc-local-phase-change-v1"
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
PRECIPITATION_SIGN_SCOPE = {
    "experiment": "bounded_precipitation_sign_replay_and_matrix",
    "site": "temperate_freezethaw",
    "day_count": 34,
    "integration_timestep_seconds": [900.0, 450.0, 225.0],
    "serialized": True,
    "production_timestep_selected": False,
    "annual_run_enabled": False,
    "multisite_run_enabled": False,
    "production_run_enabled": False,
}
PRECIPITATION_CACHE_PATHS = {
    "temperate_freezethaw": ["p.drivers.P_snow"],
    "semiarid_drydown": [],
    "wet_tropical": [
        "p.drivers.P_liq",
        "p.soil.infiltration",
        "p.soil.top_bc.heat",
        "p.soil.top_bc.water",
    ],
    "boreal_permafrost": ["p.drivers.P_snow"],
}
PRECIPITATION_CACHE_POLICY = {
    "schema": "climaland-casa-clm5bgc-cache-boundary-formula-policy-v1",
    "acceptance": "observed changed leaf paths require exact per-site formula certification",
    "formula": {
        "native_precipitation": "source_zero ? +0.0 : -source",
        "surface_runoff": "R_s = abs(P_liq - infiltration)",
        "top_boundary_water": "water = infiltration + vapor_flux_liq",
        "top_boundary_heat": "heat = R_n + lhf + shf + infiltration * liquid_internal_energy",
    },
    "expected_changed_leaf_paths": PRECIPITATION_CACHE_PATHS,
}
HYDROLOGY_ROUNDOFF_ALLOWANCE = 64 * math.ulp(1.0)
HYDROLOGY_INVARIANT_POLICY = {
    "checked_states": "initial state and every completed integration step",
    "finite_fields": [
        "soil.ρe_int",
        "soil.ϑ_l",
        "soil.θ_i",
        "reconstructed_soil_temperature",
    ],
    "negative_roundoff_allowance_fraction": HYDROLOGY_ROUNDOFF_ALLOWANCE,
    "temperature_acceptance": (
        "finite successful reconstruction; extrema recorded without a policy range"
    ),
}
INITIALIZATION_MAPPINGS = {
    "liquid_mapping": "H2OSOI_LIQ / (liquid density * layer thickness) -> soil.ϑ_l",
    "ice_mapping": "H2OSOI_ICE / (ice density * layer thickness) -> soil.θ_i",
    "energy_mapping": "source temperature with runtime physical liquid phase partition",
    "pressure_mapping": "not preserved; pressure relaxes under pinned native soil parameters",
}
SHA_PATTERN = "0123456789abcdef"
HDF5_SIGNATURE = b"\x89HDF\r\n\x1a\n"
SCIENTIFIC_SOURCE_EXTENSIONS = {
    ".c",
    ".cc",
    ".cpp",
    ".f",
    ".f90",
    ".h",
    ".hpp",
    ".ipynb",
    ".jl",
    ".json",
    ".md",
    ".py",
    ".sh",
    ".toml",
    ".yaml",
    ".yml",
}

MODEL_POLICY = {
    "model_type": "CASAPlantEnergyHydrologyModel",
    "carbon_model": "CASAPlantCLM5BGCSoilModel",
    "temporal_mode": "continuous_rate",
    "plant_temporal_mode": "continuous_rate",
    "soil_temporal_mode": "continuous_rate",
    "numerical_acceptance": "timestep_convergence",
    "fixed_interval_relation": "measured_difference",
}
ACTIVE_LAYER_POLICY = {
    "component": "clm5bgc_active_layer",
    "active_layer_policy": "contiguous_surface_thaw_linear_node_crossing",
    "active_layer_calendar": "no_leap_365_day",
    "active_layer_memory": "checkpointed_current_and_previous_year_maximum",
    "bedrock_transport_policy": "exact_zero_flux_and_input",
}
SCIENTIFIC_POLICY = {
    "carbon_configuration": "carbon_only",
    "nitrogen_limitation_policy": "forcing_cycle_prescribed_fpi",
    "anoxia_policy": "forcing_cycle_prescribed_anoxia",
    "root_exudation_policy": "exact_zero",
    "forcing_repetition_policy": "identical_checksummed_365_day_cycle",
}
LOCAL_PHASE_CHANGE_POLICY = {
    "enabled": True,
    "method": "local_conservative_backward_euler",
    "splitting": "first_order_lie_after_accepted_nonphase_ars111_step",
    "execution": "cpu_only_scalar_bound_constrained_bisection",
    "phase_source": "ClimaLand.Soil.phase_change_source",
    "water_policy": "fixed_water_equivalent_storage",
    "energy_policy": "fixed_internal_energy",
    "root_solver": "deterministic_bisection_for_interior_roots",
    "tolerance_policy": "16eps_scale_aware_transfer_and_residual",
    "iteration_limit_policy": "twice_floating_point_precision_bits",
    "representability_policy": (
        "adjacent_finite_opposite_sign_bracket_minimum_residual_endpoint"
    ),
    "bound_constraint_policy": "finite_endpoint_variational_inequality",
    "complementarity_policy": (
        "exact_bound_equality_and_oriented_nonnegative_multiplier"
    ),
    "depth_weighted_variational_inequality_diagnostics": {
        "scope": "accepted_variational_inequality_events_only",
        "layer_orientation": "bottom_up",
        "mass_scale": "rho_l_kg_m3_times_layer_thickness_m",
        "phase_transfer_quantity": "phase_transfer_liquid_fraction_q",
        "complementarity_reaction_quantity": (
            "discrete_residual_F_equals_q_minus_dt_times_phase_source"
        ),
        "sign_convention": "positive_q_and_F_are_freezing",
        "units": "kg_liquid_water_equivalent_m-2",
        "commit_order": (
            "after_result_certificate_water_and_energy_validation"
        ),
    },
}
CLAIMS = {
    "parity": (
        "The accepted issue #89 hybrid report is linked evidence for the fixed-interval "
        "CASA boundary and downstream CLM5BGC; it is not a parity oracle for this "
        "continuous native trajectory."
    ),
    "relaxation": (
        "Relaxation means the declared repeated-forcing annual stock and flux drift "
        "criterion passed; it does not establish coupled equilibrium or observational skill."
    ),
    "production": (
        "The production year starts from the preserved accepted relaxation restart and "
        "is excluded from the convergence decision."
    ),
}


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def valid_sha(value):
    return (
        isinstance(value, str)
        and len(value) == 64
        and all(character in SHA_PATTERN for character in value)
    )


def require_sha(value, label):
    if not valid_sha(value):
        raise ValueError(f"invalid {label} SHA-256")


def load_json(path):
    with open(path, encoding="utf-8") as stream:
        return json.load(stream)


def write_json(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="ascii", newline="\n") as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write("\n")
    os.replace(temporary, path)


def resolve(base, path):
    if not isinstance(path, str) or not path:
        raise ValueError("artifact path is absent")
    return path if os.path.isabs(path) else os.path.normpath(os.path.join(base, path))


def checked_artifact(base, record, label):
    if not isinstance(record, dict):
        raise ValueError(f"{label} artifact record is absent")
    require_sha(record.get("sha256"), label)
    path = resolve(base, record.get("path"))
    if sha256(path) != record["sha256"]:
        raise ValueError(f"{label} checksum mismatch")
    return path


def scientific_source(path):
    return (
        os.path.splitext(path)[1].lower() in SCIENTIFIC_SOURCE_EXTENSIONS
        or os.path.basename(path).lower() == "makefile"
    )


def capture_git_source_state(output, root=None):
    if root is None:
        root = subprocess.check_output(
            [
                "git",
                "-C",
                os.path.dirname(os.path.abspath(__file__)),
                "rev-parse",
                "--show-toplevel",
            ],
            text=True,
        ).strip()
    root = os.path.abspath(root)
    output = os.path.abspath(output)
    if os.path.commonpath((root, output)) == root:
        raise ValueError("year output must be outside the ClimaLand worktree")

    revision = subprocess.check_output(
        ["git", "-C", root, "rev-parse", "HEAD"], text=True
    ).strip()
    status = subprocess.check_output(
        [
            "git",
            "-C",
            root,
            "-c",
            "core.quotePath=false",
            "status",
            "--porcelain=v1",
            "--untracked-files=all",
        ]
    )
    tracked_diff = subprocess.check_output(
        [
            "git",
            "-C",
            root,
            "diff",
            "--binary",
            "--full-index",
            "--no-ext-diff",
            "--no-textconv",
            "HEAD",
            "--",
        ]
    )
    untracked = subprocess.check_output(
        ["git", "-C", root, "ls-files", "--others", "--exclude-standard", "-z"]
    )
    untracked_paths = sorted(
        os.fsdecode(path) for path in untracked.split(b"\0") if path
    )
    source_records = [
        {"path": path, "sha256": sha256(os.path.join(root, path))}
        for path in untracked_paths
        if scientific_source(path) and os.path.isfile(os.path.join(root, path))
    ]

    os.makedirs(output, exist_ok=True)
    status_path = os.path.join(output, "source_state_status.txt")
    diff_path = os.path.join(output, "source_state_tracked.diff")
    with open(status_path, "wb") as stream:
        stream.write(status)
    with open(diff_path, "wb") as stream:
        stream.write(tracked_diff)

    def artifact(path):
        return {
            "path": os.path.basename(path),
            "sha256": sha256(path),
            "bytes": os.path.getsize(path),
        }

    return {
        "head_revision": revision,
        "dirty": bool(status),
        "status_porcelain_v1": artifact(status_path),
        "tracked_diff": artifact(diff_path),
        "untracked_scientific_sources": source_records,
    }


def checked_source_state_artifact(base, record, label):
    if not isinstance(record, dict) or set(record) != {"path", "sha256", "bytes"}:
        raise ValueError(f"{label} artifact record changed")
    path = checked_artifact(base, record, label)
    base = os.path.abspath(base)
    path = os.path.abspath(path)
    if os.path.commonpath((base, path)) != base:
        raise ValueError(f"{label} artifact escapes the year directory")
    byte_count = record.get("bytes")
    if (
        not isinstance(byte_count, int)
        or isinstance(byte_count, bool)
        or byte_count < 0
        or os.path.getsize(path) != byte_count
    ):
        raise ValueError(f"{label} byte count changed")
    return path


def validate_runner_source_state(base, provenance):
    source_state = provenance.get("source_state")
    if not isinstance(source_state, dict):
        raise ValueError("native runner provenance omits source_state")
    revision = source_state.get("head_revision")
    if (
        not isinstance(revision, str)
        or len(revision) not in (40, 64)
        or any(character not in SHA_PATTERN for character in revision)
    ):
        raise ValueError("invalid native runner Git revision")
    if provenance.get("climaland_revision") != revision:
        raise ValueError("native runner Git revision linkage changed")
    dirty = source_state.get("dirty")
    if not isinstance(dirty, bool):
        raise ValueError("native runner dirty state is not Boolean")

    status_path = checked_source_state_artifact(
        base, source_state.get("status_porcelain_v1"), "source status"
    )
    diff_path = checked_source_state_artifact(
        base, source_state.get("tracked_diff"), "tracked source diff"
    )
    with open(status_path, "rb") as stream:
        status = stream.read()
    with open(diff_path, "rb") as stream:
        tracked_diff = stream.read()
    if bool(status) != dirty:
        raise ValueError("native runner dirty state contradicts source status")

    records = source_state.get("untracked_scientific_sources")
    if not isinstance(records, list):
        raise ValueError("untracked scientific source records are absent")
    paths = []
    for record in records:
        if not isinstance(record, dict) or set(record) != {"path", "sha256"}:
            raise ValueError("invalid untracked scientific source record")
        path = record["path"]
        if (
            not isinstance(path, str)
            or not path
            or os.path.isabs(path)
            or os.path.normpath(path) != path
            or path == ".."
            or path.startswith("../")
            or not scientific_source(path)
        ):
            raise ValueError("invalid untracked scientific source path")
        require_sha(record["sha256"], f"untracked scientific source {path}")
        paths.append(path)
    if paths != sorted(set(paths)):
        raise ValueError("untracked scientific source records are not sorted and unique")
    if not dirty and (tracked_diff or records):
        raise ValueError("clean source state contains dirty source evidence")


def validate_annual_evidence(path, expected_sha):
    require_sha(expected_sha, "annual hybrid report")
    if sha256(path) != expected_sha:
        raise ValueError("annual hybrid report checksum mismatch")
    with open(path, "rb") as stream:
        report = tomllib.load(stream)
    if report.get("schema") != ANNUAL_SCHEMA or report.get("accepted") is not True:
        raise ValueError("issue #89 annual hybrid report is not accepted")
    if tuple(report.get("site_order", ())) != SITES:
        raise ValueError("annual hybrid site order changed")
    sites = report.get("site", [])
    if [site.get("site") for site in sites] != list(SITES):
        raise ValueError("annual hybrid site evidence is incomplete")
    if not all(site.get("accepted") is True for site in sites):
        raise ValueError("one or more annual hybrid sites did not pass")
    require_sha(
        report.get("accepted_restart_sha256"),
        "annual evidence accepted_restart_sha256",
    )
    base = os.path.dirname(path)
    pinned = (
        ("annual_manifest", "annual_manifest_sha256"),
        ("litter_manifest", "litter_manifest_sha256"),
        ("ten_day_gate_report", "ten_day_gate_report_sha256"),
        ("input_receipt", "input_receipt_sha256"),
        ("forcing_provenance_source", "forcing_provenance_sha256"),
        ("reference_run_provenance_source", "reference_run_provenance_sha256"),
    )
    for path_key, sha_key in pinned:
        require_sha(report.get(sha_key), f"annual evidence {sha_key}")
        artifact = resolve(base, report.get(path_key))
        if sha256(artifact) != report[sha_key]:
            raise ValueError(f"annual evidence changed: {path_key}")
    return report


def validate_forcing_evidence(
    path,
    annual_report,
    expected_schema=FORCING_SCHEMA,
    expected_precipitation_receipt=None,
    expected_site_provider=None,
):
    manifest = load_json(path)
    expected = {
        "schema": expected_schema,
        "calendar": "365_day",
        "day_count": 365,
        "interval_seconds": 1800,
        "record_count": 365 * 48,
        "site_order": list(SITES),
    }
    for name, value in expected.items():
        if manifest.get(name) != value:
            raise ValueError(f"native forcing manifest has invalid {name}")
    base = os.path.dirname(os.path.abspath(path))
    for manifest_key, report_key, label in (
        ("source_annual_manifest", "annual_manifest_sha256", "annual manifest"),
        ("casa_litter_manifest", "litter_manifest_sha256", "CASA litter manifest"),
    ):
        record = manifest.get(manifest_key)
        checked_artifact(base, record, f"native forcing {label}")
        if record["sha256"] != annual_report.get(report_key):
            raise ValueError(f"native forcing {label} differs from issue #89 evidence")
    restart = manifest.get("source_clm_restart")
    checked_artifact(base, restart, "native forcing CLM restart")
    if restart["sha256"] != annual_report.get("accepted_restart_sha256"):
        raise ValueError("native forcing CLM restart differs from issue #89 evidence")
    if expected_schema == VERSIONED_FORCING_SCHEMA:
        if manifest.get("precipitation_sign_conversion") != expected_precipitation_receipt:
            raise ValueError("native forcing precipitation-sign receipt changed")
        if manifest.get("site_provider") != expected_site_provider:
            raise ValueError("native forcing site-provider receipt changed")
        checked_artifact(base, manifest["site_provider"], "native forcing site provider")
        sites = manifest.get("site_forcing", ())
        if [record.get("site") for record in sites] != list(SITES):
            raise ValueError("native forcing site artifacts are incomplete")
        for record in sites:
            checked_artifact(base, record, f"{record.get('site')} forcing")
    return manifest


def validate_initialization_receipt(bundle, expected_forcing_sha=None):
    receipt = bundle.get("initialization_receipt")
    if not isinstance(receipt, dict):
        raise ValueError("restart bundle omits initialization receipt")
    if receipt.get("schema") != INITIALIZATION_RECEIPT_SCHEMA:
        raise ValueError("unexpected initialization receipt schema")
    if receipt.get("policy") != INITIALIZATION_POLICY:
        raise ValueError("native initialization policy changed")
    for name, value in INITIALIZATION_MAPPINGS.items():
        if receipt.get(name) != value:
            raise ValueError(f"native initialization {name.replace('_', ' ')} changed")
    require_sha(
        receipt.get("forcing_manifest_sha256"),
        "initialization receipt forcing manifest",
    )
    if (
        expected_forcing_sha is not None
        and receipt["forcing_manifest_sha256"] != expected_forcing_sha
    ):
        raise ValueError("initialization receipt forcing manifest changed")
    sites = receipt.get("site", [])
    if [record.get("site") for record in sites] != list(SITES):
        raise ValueError("initialization receipt site coverage changed")
    numeric = (
        "source_liquid_water_kg_m2",
        "native_augmented_liquid_water_kg_m2",
        "source_ice_water_kg_m2",
        "native_ice_water_kg_m2",
        "source_temperature_max_abs_error_K",
        "native_internal_energy_J_m2",
    )
    for record in sites:
        if record.get("schema") != INITIALIZATION_SITE_SCHEMA:
            raise ValueError("unexpected initialization site receipt schema")
        if record.get("policy") != INITIALIZATION_POLICY:
            raise ValueError("initialization site policy changed")
        if any(
            not isinstance(record.get(name), (int, float))
            or not math.isfinite(record[name])
            for name in numeric
        ):
            raise ValueError("initialization site receipt contains nonfinite values")
        for source, native, label in (
            (
                "source_liquid_water_kg_m2",
                "native_augmented_liquid_water_kg_m2",
                "liquid-water",
            ),
            ("source_ice_water_kg_m2", "native_ice_water_kg_m2", "ice-water"),
        ):
            tolerance = 256 * math.ulp(1.0) * max(abs(record[source]), 1)
            if abs(record[native] - record[source]) > tolerance:
                raise ValueError(f"initialization receipt {label} mass changed")
        temperature_tolerance = 256 * math.ulp(1.0) * 400
        if record["source_temperature_max_abs_error_K"] > temperature_tolerance:
            raise ValueError("initialization receipt source temperature changed")
    return receipt


def validate_time_stepping(config, forcing_interval_seconds=1800):
    policy = config.get("time_stepping")
    if not isinstance(policy, dict):
        raise ValueError("relaxation configuration omits time stepping")
    if policy.get("forcing_interval_seconds") != forcing_interval_seconds:
        raise ValueError("configured forcing interval differs from forcing evidence")
    if policy.get("imex_algorithm") != "ARS111":
        raise ValueError("native IMEX algorithm changed")
    if policy.get("newton_max_iterations") != 3:
        raise ValueError("native Newton iteration policy changed")
    if policy.get("jacobian_update_policy") != "every_newton_iteration":
        raise ValueError("native Jacobian update policy changed")
    timestep = policy.get("integration_timestep_seconds")
    if (
        isinstance(timestep, bool)
        or not isinstance(timestep, (int, float))
        or not math.isfinite(timestep)
        or timestep <= 0
        or not (YEAR_SECONDS / timestep).is_integer()
        or not (forcing_interval_seconds / timestep).is_integer()
    ):
        raise ValueError(
            "integration timestep must divide the forcing interval and no-leap year exactly"
        )
    return float(timestep)


def validate_hydrology_invariants(record, site, config):
    if not isinstance(record, dict) or record.get("schema") != HYDROLOGY_INVARIANT_SCHEMA:
        raise ValueError(f"{site}: per-step hydrology invariant evidence changed")
    if record.get("policy") != HYDROLOGY_INVARIANT_POLICY:
        raise ValueError(f"{site}: per-step hydrology invariant policy changed")
    timestep = validate_time_stepping(config)
    if record.get("forcing_interval_seconds") != config["time_stepping"][
        "forcing_interval_seconds"
    ]:
        raise ValueError(f"{site}: hydrology invariant forcing interval changed")
    if float(record.get("integration_timestep_seconds", math.nan)) != timestep:
        raise ValueError(f"{site}: hydrology invariant integration timestep changed")
    expected_count = int(YEAR_SECONDS / timestep) + 1
    if (
        record.get("checked_state_count") != expected_count
        or record.get("expected_state_count") != expected_count
    ):
        raise ValueError(f"{site}: per-step hydrology invariant coverage is incomplete")
    if record.get("all_finite") is not True or record.get("accepted") is not True:
        raise ValueError(f"{site}: per-step hydrology invariants did not pass")
    names = (
        "minimum_reconstructed_temperature_K",
        "maximum_reconstructed_temperature_K",
        "minimum_augmented_liquid_fraction",
        "minimum_ice_fraction",
    )
    if any(
        not isinstance(record.get(name), (int, float))
        or not math.isfinite(record[name])
        for name in names
    ):
        raise ValueError(f"{site}: hydrology invariant extrema contain nonfinite values")
    if record["minimum_reconstructed_temperature_K"] > record[
        "maximum_reconstructed_temperature_K"
    ]:
        raise ValueError(f"{site}: reconstructed temperature extrema are reversed")
    if record["minimum_augmented_liquid_fraction"] < -HYDROLOGY_ROUNDOFF_ALLOWANCE:
        raise ValueError(f"{site}: augmented liquid fraction is negative beyond roundoff")
    if record["minimum_ice_fraction"] < -HYDROLOGY_ROUNDOFF_ALLOWANCE:
        raise ValueError(f"{site}: ice fraction is negative beyond roundoff")
    return record


def validate_local_phase_change(record, site, config, layer_count):
    if not isinstance(record, dict) or record.get("schema") != LOCAL_PHASE_CHANGE_SCHEMA:
        raise ValueError(f"{site}: local phase-change evidence changed")
    if record.get("policy") != LOCAL_PHASE_CHANGE_POLICY:
        raise ValueError(f"{site}: local phase-change policy changed")
    timestep = validate_time_stepping(config)
    expected_steps = int(YEAR_SECONDS / timestep)
    expected_solves = expected_steps * layer_count
    if float(record.get("configured_timestep_seconds", math.nan)) != timestep:
        raise ValueError(f"{site}: local phase-change configured timestep changed")
    if float(record.get("last_callback_timestep_seconds", math.nan)) != timestep:
        raise ValueError(f"{site}: local phase-change callback timestep changed")
    if record.get("expected_layer_count") != layer_count:
        raise ValueError(f"{site}: local phase-change layer count changed")
    if record.get("removed_explicit_phase_change_source_count") != 1:
        raise ValueError(f"{site}: explicit PhaseChange source removal changed")
    if record.get("completed_step_count") != expected_steps:
        raise ValueError(f"{site}: local phase-change step coverage is incomplete")
    if record.get("layer_solve_count") != expected_solves:
        raise ValueError(f"{site}: local phase-change layer coverage is incomplete")
    for name in (
        "phase_active_count",
        "bound_active_count",
        "representability_limited_count",
        "representability_certificate_checked_count",
        "representability_certificate_invalid_count",
    ):
        value = record.get(name)
        if (
            not isinstance(value, int)
            or isinstance(value, bool)
            or not 0 <= value <= expected_solves
        ):
            raise ValueError(f"{site}: invalid local phase-change {name}")
    representability_count = record["representability_limited_count"]
    if (
        record["representability_certificate_checked_count"]
        != representability_count
        or record["representability_certificate_invalid_count"] != 0
    ):
        raise ValueError(f"{site}: local phase representability certificate is invalid")
    exceeded_count = record.get("residual_tolerance_exceeded_count")
    certified_exceeded_count = record.get(
        "certified_representability_residual_tolerance_exceeded_count"
    )
    uncertified_exceeded_count = record.get(
        "uncertified_residual_tolerance_exceeded_count"
    )
    if (
        not isinstance(exceeded_count, int)
        or isinstance(exceeded_count, bool)
        or not 0 <= exceeded_count <= expected_solves
        or not isinstance(certified_exceeded_count, int)
        or isinstance(certified_exceeded_count, bool)
        or certified_exceeded_count != exceeded_count
        or certified_exceeded_count > representability_count
        or uncertified_exceeded_count != 0
    ):
        raise ValueError(f"{site}: local phase uncertified residual tolerance exceedance")
    if (
        record.get("conservation_tolerance_policy")
        != "16eps_scale_aware_water_and_bitwise_internal_energy"
    ):
        raise ValueError(f"{site}: local phase conservation policy changed")
    if (
        record.get("residual_acceptance_policy")
        != "residual_tolerance_or_adjacent_sign_change_representability_certificate"
    ):
        raise ValueError(f"{site}: local phase residual policy changed")
    maximum_iterations = record.get("maximum_iterations")
    if (
        not isinstance(maximum_iterations, int)
        or isinstance(maximum_iterations, bool)
        or not 0 <= maximum_iterations <= 2 * 53
    ):
        raise ValueError(f"{site}: invalid local phase-change iteration count")
    for name in (
        "maximum_absolute_residual",
        "maximum_residual_tolerance",
        "maximum_residual_to_tolerance_ratio",
        "maximum_representability_residual_to_tolerance_ratio",
        "maximum_absolute_phase_transfer_liquid_fraction",
        "maximum_absolute_water_equivalent_error",
        "maximum_water_equivalent_tolerance",
        "maximum_water_equivalent_error_to_tolerance_ratio",
        "maximum_absolute_internal_energy_error_J_m3",
        "internal_energy_tolerance_J_m3",
    ):
        value = record.get(name)
        if (
            isinstance(value, bool)
            or not isinstance(value, (int, float))
            or not math.isfinite(value)
            or value < 0
        ):
            raise ValueError(f"{site}: invalid local phase-change {name}")
    residual_ratio = record["maximum_residual_to_tolerance_ratio"]
    representability_ratio = record[
        "maximum_representability_residual_to_tolerance_ratio"
    ]
    if record["maximum_residual_tolerance"] <= 0:
        raise ValueError(f"{site}: local phase residual tolerance is invalid")
    if residual_ratio > 1 and (
        representability_count == 0 or residual_ratio != representability_ratio
    ):
        raise ValueError(
            f"{site}: local phase residual lacks a representability certificate"
        )
    if representability_count == 0 and representability_ratio != 0:
        raise ValueError(f"{site}: local phase representability certificate is invalid")
    certificate = record.get("maximum_representability_certificate")
    if representability_count == 0:
        if certificate is not None:
            raise ValueError(f"{site}: local phase representability certificate is unexpected")
    else:
        if not isinstance(certificate, dict):
            raise ValueError(f"{site}: local phase representability certificate is missing")
        step = certificate.get("completed_step")
        layer = certificate.get("bottom_up_layer")
        if (
            not isinstance(step, int)
            or isinstance(step, bool)
            or not 1 <= step <= expected_steps
            or not isinstance(layer, int)
            or isinstance(layer, bool)
            or not 1 <= layer <= layer_count
            or certificate.get("convergence_reason") != "representability_limited"
        ):
            raise ValueError(f"{site}: local phase representability certificate index changed")
        certificate_values = {}
        for name in (
            "final_bracket_lower",
            "final_bracket_upper",
            "final_bracket_width",
            "final_lower_residual",
            "final_upper_residual",
            "phase_transfer_liquid_fraction",
            "residual",
            "residual_tolerance",
            "residual_to_tolerance_ratio",
        ):
            value = certificate.get(name)
            if (
                isinstance(value, bool)
                or not isinstance(value, (int, float))
                or not math.isfinite(value)
            ):
                raise ValueError(
                    f"{site}: local phase representability certificate is nonfinite"
                )
            certificate_values[name] = float(value)
        lower = certificate_values["final_bracket_lower"]
        upper = certificate_values["final_bracket_upper"]
        lower_residual = certificate_values["final_lower_residual"]
        upper_residual = certificate_values["final_upper_residual"]
        select_lower = abs(lower_residual) <= abs(upper_residual)
        selected_endpoint = "lower" if select_lower else "upper"
        selected_transfer = lower if select_lower else upper
        selected_residual = lower_residual if select_lower else upper_residual
        expected_tolerance = 16 * math.ulp(1.0) * max(
            1.0,
            abs(selected_transfer),
            abs(selected_transfer - selected_residual),
        )
        if (
            math.nextafter(lower, math.inf) != upper
            or certificate_values["final_bracket_width"] != upper - lower
            or lower_residual == 0
            or upper_residual == 0
            or math.copysign(1.0, lower_residual)
            == math.copysign(1.0, upper_residual)
            or certificate.get("selected_bracket_endpoint") != selected_endpoint
            or certificate_values["phase_transfer_liquid_fraction"]
            != selected_transfer
            or certificate_values["residual"] != selected_residual
            or certificate_values["residual_tolerance"] != expected_tolerance
            or certificate_values["residual_to_tolerance_ratio"]
            != abs(selected_residual) / expected_tolerance
            or certificate_values["residual_to_tolerance_ratio"]
            != representability_ratio
            or (certificate_values["residual_to_tolerance_ratio"] > 1)
            != (certified_exceeded_count > 0)
            or abs(certificate_values["residual"])
            > record["maximum_absolute_residual"]
            or certificate_values["residual_tolerance"]
            > record["maximum_residual_tolerance"]
        ):
            raise ValueError(f"{site}: local phase representability certificate changed")
    if (
        record["maximum_water_equivalent_tolerance"] <= 0
        or record["maximum_water_equivalent_error_to_tolerance_ratio"] > 1
        or record["maximum_absolute_water_equivalent_error"]
        > record["maximum_water_equivalent_tolerance"]
    ):
        raise ValueError(f"{site}: local phase water conservation failed")
    if (
        record["internal_energy_tolerance_J_m3"] != 0
        or record["maximum_absolute_internal_energy_error_J_m3"] != 0
    ):
        raise ValueError(f"{site}: local phase internal energy changed")
    for name in (
        "last_pre_phase_active_layer_depth_m",
        "last_post_phase_active_layer_depth_m",
    ):
        value = record.get(name)
        if not isinstance(value, (int, float)) or not math.isfinite(value):
            raise ValueError(f"{site}: invalid local phase-change active-layer depth")
    if record.get("accepted") is not True:
        raise ValueError(f"{site}: local phase-change evidence is not accepted")
    return record


def validate_restart_bundle(
    path,
    expected_sha=None,
    expected_time=None,
    expected_forcing_sha=None,
    expected_schema=RESTART_SCHEMA,
):
    if expected_sha is not None:
        require_sha(expected_sha, "restart bundle")
        if sha256(path) != expected_sha:
            raise ValueError("restart bundle checksum mismatch")
    bundle = load_json(path)
    if bundle.get("schema") != expected_schema:
        raise ValueError("unexpected restart bundle schema")
    if tuple(bundle.get("site_order", ())) != SITES:
        raise ValueError("restart bundle site order changed")
    if bundle.get("contains_active_layer_memory") is not True:
        raise ValueError("restart bundle omits active-layer memory")
    validate_initialization_receipt(bundle, expected_forcing_sha)
    time_seconds = bundle.get("time_seconds")
    if not isinstance(time_seconds, int) or time_seconds < 0:
        raise ValueError("restart bundle time is invalid")
    if expected_time is not None and time_seconds != expected_time:
        raise ValueError("restart bundle time does not match the workflow year")
    entries = bundle.get("site_restart", [])
    if [entry.get("site") for entry in entries] != list(SITES):
        raise ValueError("restart bundle site artifacts are incomplete")
    base = os.path.dirname(path)
    for entry in entries:
        restart = checked_artifact(base, entry, f"{entry.get('site')} restart")
        with open(restart, "rb") as stream:
            if stream.read(len(HDF5_SIGNATURE)) != HDF5_SIGNATURE:
                raise ValueError(f"{restart}: restart is not HDF5")
    return bundle


def require_finite_vector(values, length, label):
    if not isinstance(values, list) or len(values) != length:
        raise ValueError(f"{label} must have {length} entries")
    if any(not isinstance(value, (int, float)) or not math.isfinite(value) for value in values):
        raise ValueError(f"{label} contains nonfinite values")
    return [float(value) for value in values]


def require_series_table(table, names, length, label):
    if not isinstance(table, dict) or set(table) != set(names):
        raise ValueError(f"{label} fields changed")
    return {
        name: require_finite_vector(table[name], length, f"{label} {name}")
        for name in names
    }


def require_finite_matrix(values, records, width, label):
    if not isinstance(values, list) or len(values) != records:
        raise ValueError(f"{label} must have {records} records")
    return [
        require_finite_vector(row, width, f"{label} record {index}")
        for index, row in enumerate(values, start=1)
    ]


def require_matrix_table(table, names, records, width, label):
    if not isinstance(table, dict) or set(table) != set(names):
        raise ValueError(f"{label} fields changed")
    return {
        name: require_finite_matrix(
            table[name], records, width, f"{label} {name}"
        )
        for name in names
    }


def close(a, b):
    return math.isclose(a, b, rel_tol=2e-12, abs_tol=2e-13)


def vector_close(left, right):
    return len(left) == len(right) and all(close(a, b) for a, b in zip(left, right))


def mean_rows(rows):
    return [sum(values) / len(rows) for values in zip(*rows)]


def finite_number(value):
    return (
        not isinstance(value, bool)
        and isinstance(value, (int, float))
        and math.isfinite(value)
    )


def validate_precipitation_conversion_receipt(receipt):
    variable_keys = {
        "raw_canonical_sha256",
        "native_canonical_sha256",
        "raw_min",
        "raw_max",
        "native_min",
        "native_max",
        "maximum_relation_error",
    }
    sites = receipt.get("site", ())
    if [record.get("site") for record in sites] != list(SITES):
        raise ValueError("versioned precipitation-sign site coverage changed")
    for site_record in sites:
        conversion = site_record.get("conversion", {})
        if conversion.get("policy") != PRECIPITATION_SIGN_POLICY:
            raise ValueError("versioned site precipitation-sign policy changed")
        variables = conversion.get("variable", {})
        if set(variables) != {"RAIN", "SNOW"}:
            raise ValueError("versioned precipitation variable coverage changed")
        for name, record in variables.items():
            if not isinstance(record, dict) or set(record) != variable_keys:
                raise ValueError(f"versioned {name} conversion receipt fields changed")
            require_sha(record["raw_canonical_sha256"], f"versioned {name} raw")
            require_sha(record["native_canonical_sha256"], f"versioned {name} native")
            if set(record["raw_canonical_sha256"]) == {"0"} or set(
                record["native_canonical_sha256"]
            ) == {"0"}:
                raise ValueError(f"versioned {name} canonical digest is zero")
            numeric = tuple(record[key] for key in variable_keys if "sha256" not in key)
            if not all(finite_number(value) for value in numeric):
                raise ValueError(f"versioned {name} conversion receipt is nonfinite")
            if (
                record["raw_min"] != 0.0
                or record["raw_max"] < record["raw_min"]
                or record["native_max"] != 0.0
                or math.copysign(1.0, record["native_max"]) != 1.0
                or record["native_min"] > record["native_max"]
            ):
                raise ValueError(f"versioned {name} precipitation signs changed")
            if (
                record["maximum_relation_error"] != 0.0
                or record["native_min"] != -record["raw_max"] * 1e-3
            ):
                raise ValueError(f"versioned {name} precipitation relation changed")


def singleton_number(record, name, label):
    value = record.get(name)
    if not isinstance(value, list) or len(value) != 1 or not finite_number(value[0]):
        raise ValueError(f"{label} {name} must be a finite singleton")
    return value[0]


def validate_cache_boundary_formula_receipt(site, comparison):
    expected_paths = PRECIPITATION_CACHE_PATHS[site]
    receipt = comparison.get("boundary_formula_receipt", {})
    if comparison.get("different_leaf_paths") != expected_paths:
        raise ValueError(f"{site}: rebuilt-cache changed paths changed")
    if receipt.get("accepted") is not True:
        raise ValueError(f"{site}: cache-boundary formula is not accepted")
    if receipt.get("certified_changed_leaf_paths") != expected_paths:
        raise ValueError(f"{site}: cache-boundary formula certification changed")
    for name in ("predecessor_cache_sha256", "versioned_cache_sha256"):
        require_sha(comparison.get(name), f"{site} {name}")
        if set(comparison[name]) == {"0"}:
            raise ValueError(f"{site}: aggregate cache digest is zero")
    if not expected_paths:
        if (
            set(receipt) != {"accepted", "certified_changed_leaf_paths", "status"}
            or receipt.get("status") != "not_applicable_bitwise_equal_cache"
            or comparison["predecessor_cache_sha256"]
            != comparison["versioned_cache_sha256"]
        ):
            raise ValueError(f"{site}: bitwise-equal cache evidence changed")
        return

    state_keys = {
        "P_liq_m_s",
        "P_snow_m_s",
        "infiltration_m_s",
        "surface_runoff_m_s",
        "top_boundary_water_m_s",
        "top_boundary_heat_W_m2",
        "vapor_flux_liq_m_s",
        "net_radiation_W_m2",
        "latent_heat_flux_W_m2",
        "sensible_heat_flux_W_m2",
        "liquid_internal_energy_J_m3",
    }
    delta_to_state = {
        "P_liq": "P_liq_m_s",
        "P_snow": "P_snow_m_s",
        "infiltration": "infiltration_m_s",
        "runoff": "surface_runoff_m_s",
        "water": "top_boundary_water_m_s",
        "heat": "top_boundary_heat_W_m2",
        "vapor": "vapor_flux_liq_m_s",
        "radiation": "net_radiation_W_m2",
        "latent": "latent_heat_flux_W_m2",
        "sensible": "sensible_heat_flux_W_m2",
        "liquid_internal_energy": "liquid_internal_energy_J_m3",
    }
    if set(receipt) != {
        "accepted",
        "certified_changed_leaf_paths",
        "formula",
        "predecessor",
        "versioned",
        "delta",
        "predecessor_liquid_internal_energy_J_m3",
        "versioned_liquid_internal_energy_J_m3",
    } or receipt.get("formula") != PRECIPITATION_CACHE_POLICY["formula"]:
        raise ValueError(f"{site}: cache-boundary formula receipt fields changed")
    predecessor = receipt.get("predecessor", {})
    versioned = receipt.get("versioned", {})
    delta = receipt.get("delta", {})
    if set(predecessor) != state_keys or set(versioned) != state_keys:
        raise ValueError(f"{site}: cache-boundary state fields changed")
    if set(delta) != set(delta_to_state):
        raise ValueError(f"{site}: cache-boundary delta fields changed")
    old = {
        name: singleton_number(predecessor, name, f"{site} predecessor")
        for name in state_keys
    }
    new = {
        name: singleton_number(versioned, name, f"{site} versioned")
        for name in state_keys
    }
    deltas = {
        name: singleton_number(delta, name, f"{site} delta")
        for name in delta_to_state
    }
    for name in ("P_liq_m_s", "P_snow_m_s"):
        expected = 0.0 if old[name] == 0.0 else -old[name]
        if (
            old[name] < 0.0
            or new[name] > 0.0
            or (old[name] == 0.0 and math.copysign(1.0, old[name]) != 1.0)
            or (new[name] == 0.0 and math.copysign(1.0, new[name]) != 1.0)
            or new[name] != expected
        ):
            raise ValueError(f"{site}: cache precipitation sign transform changed")
    common = (
        "vapor_flux_liq_m_s",
        "net_radiation_W_m2",
        "latent_heat_flux_W_m2",
        "sensible_heat_flux_W_m2",
        "liquid_internal_energy_J_m3",
    )
    if any(new[name] != old[name] for name in common):
        raise ValueError(f"{site}: cache formula common term changed")
    for label, state in (("predecessor", old), ("versioned", new)):
        if state["surface_runoff_m_s"] != abs(
            state["P_liq_m_s"] - state["infiltration_m_s"]
        ):
            raise ValueError(f"{site}: {label} runoff formula changed")
        if state["top_boundary_water_m_s"] != (
            state["infiltration_m_s"] + state["vapor_flux_liq_m_s"]
        ):
            raise ValueError(f"{site}: {label} water-boundary formula changed")
        if state["top_boundary_heat_W_m2"] != (
            state["net_radiation_W_m2"]
            + state["latent_heat_flux_W_m2"]
            + state["sensible_heat_flux_W_m2"]
            + state["infiltration_m_s"] * state["liquid_internal_energy_J_m3"]
        ):
            raise ValueError(f"{site}: {label} heat-boundary formula changed")
    for name, state_name in delta_to_state.items():
        if deltas[name] != new[state_name] - old[state_name]:
            raise ValueError(f"{site}: {name} cache delta changed")
    for name, state_name in (
        ("predecessor_liquid_internal_energy_J_m3", "liquid_internal_energy_J_m3"),
        ("versioned_liquid_internal_energy_J_m3", "liquid_internal_energy_J_m3"),
    ):
        side = old if name.startswith("predecessor") else new
        if singleton_number(receipt, name, site) != side[state_name]:
            raise ValueError(f"{site}: duplicated liquid-energy evidence changed")


def validate_precipitation_sign_config(config, base, forcing_path, restart_path):
    forcing = load_json(forcing_path)
    restart = load_json(restart_path)
    schemas = (forcing.get("schema"), restart.get("schema"))
    if schemas == (FORCING_SCHEMA, RESTART_SCHEMA):
        return None
    if schemas != (VERSIONED_FORCING_SCHEMA, VERSIONED_RESTART_SCHEMA):
        return None
    if config.get("production_timestep_selected") is not False:
        raise ValueError("versioned precipitation-sign config selects a production timestep")
    if config.get("bounded_experiment_scope") != PRECIPITATION_SIGN_SCOPE:
        raise ValueError("versioned precipitation-sign experiment scope changed")
    conversion = forcing.get("precipitation_sign_conversion")
    if (
        not isinstance(conversion, dict)
        or conversion.get("policy") != PRECIPITATION_SIGN_POLICY
        or config.get("precipitation_sign_conversion") != conversion
        or restart.get("precipitation_sign_conversion") != conversion
    ):
        raise ValueError("versioned precipitation-sign receipt changed")
    validate_precipitation_conversion_receipt(conversion)

    provider = config.get("site_provider")
    checked_artifact(base, provider, "versioned site provider")
    if forcing.get("site_provider") != provider or restart.get("site_provider") != provider:
        raise ValueError("versioned site-provider cross-link changed")
    if restart.get("forcing_manifest") != config.get("forcing_cycle_manifest"):
        raise ValueError("versioned restart forcing cross-link changed")

    predecessor_config_record = config.get("predecessor_precipitation_config")
    predecessor_config_path = checked_artifact(
        base, predecessor_config_record, "predecessor precipitation config"
    )
    predecessor_config = load_json(predecessor_config_path)
    predecessor_forcing = config.get("predecessor_forcing_cycle_manifest")
    predecessor_restart = config.get("predecessor_initial_restart_bundle")
    if predecessor_config.get("forcing_cycle_manifest") != predecessor_forcing:
        raise ValueError("predecessor forcing config cross-link changed")
    if predecessor_config.get("initial_restart_bundle") != predecessor_restart:
        raise ValueError("predecessor restart config cross-link changed")
    checked_artifact(base, predecessor_forcing, "predecessor forcing manifest")
    checked_artifact(base, predecessor_restart, "predecessor restart bundle")
    predecessor_held = config.get("predecessor_held_config")
    if predecessor_config.get("predecessor_held_config") != predecessor_held:
        raise ValueError("predecessor held-config cross-link changed")
    checked_artifact(base, predecessor_held, "predecessor held config")
    if restart.get("predecessor_forcing_manifest") != predecessor_forcing:
        raise ValueError("restart predecessor forcing cross-link changed")
    if restart.get("predecessor_restart_bundle") != predecessor_restart:
        raise ValueError("restart predecessor bundle cross-link changed")

    predecessor_forcing_data = load_json(
        resolve(base, predecessor_forcing.get("path"))
    )
    predecessor_provider = config.get("predecessor_site_provider_receipt")
    if predecessor_forcing_data.get("site_provider") != predecessor_provider:
        raise ValueError("predecessor provider forcing receipt changed")
    if restart.get("predecessor_site_provider_receipt") != predecessor_provider:
        raise ValueError("restart predecessor-provider receipt changed")
    recovered = config.get("recovered_exact_predecessor_source")
    if restart.get("recovered_exact_predecessor_source") != recovered:
        raise ValueError("recovered predecessor-source cross-link changed")
    if (
        not isinstance(recovered, dict)
        or recovered.get("schema")
        != "climaland-casa-clm5bgc-recovered-predecessor-source-v1"
        or recovered.get("recovery_method")
        != "exact_inverse_of_preserved_post_receipt_source_patches"
        or recovered.get("legacy_manifest_unmodified") is not True
        or recovered.get("expected_legacy_receipt") != predecessor_provider
    ):
        raise ValueError("recovered predecessor-source receipt changed")
    archive = recovered.get("archive")
    if not isinstance(archive, dict) or archive.get("sha256") != predecessor_provider.get(
        "sha256"
    ):
        raise ValueError("recovered predecessor-source checksum changed")
    checked_artifact(base, archive, "recovered predecessor provider")

    comparisons = restart.get("rebuilt_cache_comparison", ())
    if config.get("rebuilt_cache_formula_receipt") != comparisons:
        raise ValueError("rebuilt-cache receipt cross-link changed")
    if config.get("cache_boundary_formula_policy") != PRECIPITATION_CACHE_POLICY:
        raise ValueError("cache-boundary formula policy changed")
    if [record.get("site") for record in comparisons] != list(SITES):
        raise ValueError("rebuilt-cache site coverage changed")
    for comparison in comparisons:
        site = comparison["site"]
        validate_cache_boundary_formula_receipt(site, comparison)
    if restart.get("initialization_receipt_predecessor_equal") is not True:
        raise ValueError("versioned initialization receipt changed from predecessor")
    cache_policy = restart.get("cache_policy", {})
    if (
        cache_policy.get("comparison_implementation_sha256") != provider["sha256"]
        or cache_policy.get("predecessor_model_source_sha256")
        != predecessor_provider["sha256"]
    ):
        raise ValueError("versioned cache comparison source receipt changed")
    return {
        "forcing_schema": VERSIONED_FORCING_SCHEMA,
        "restart_schema": VERSIONED_RESTART_SCHEMA,
        "precipitation_receipt": conversion,
        "site_provider": provider,
    }


def sum_rows(rows):
    return [sum(values) for values in zip(*rows)]


def validate_geometry(data, site):
    if not isinstance(data, dict) or data.get("orientation") != "surface_to_bedrock":
        raise ValueError(f"{site}: layer geometry identity changed")
    layer_count = data.get("layer_count")
    face_count = data.get("face_count")
    if not isinstance(layer_count, int) or layer_count < 1 or face_count != layer_count + 1:
        raise ValueError(f"{site}: layer or face dimension is invalid")
    faces = require_finite_vector(data.get("face_depth_m"), face_count, f"{site} face depth")
    centers = require_finite_vector(
        data.get("layer_center_depth_m"), layer_count, f"{site} layer center"
    )
    thickness = require_finite_vector(
        data.get("layer_thickness_m"), layer_count, f"{site} layer thickness"
    )
    if faces[0] != 0.0 or any(right <= left for left, right in zip(faces, faces[1:])):
        raise ValueError(f"{site}: face depths are not strictly increasing from the surface")
    for index in range(layer_count):
        if not close(thickness[index], faces[index + 1] - faces[index]) or not close(
            centers[index], (faces[index] + faces[index + 1]) / 2
        ):
            raise ValueError(f"{site}: layer geometry is internally inconsistent")
    bedrock_depth = data.get("bedrock_depth_m")
    if not isinstance(bedrock_depth, (int, float)) or not math.isfinite(bedrock_depth):
        raise ValueError(f"{site}: bedrock depth is invalid")
    layer_mask = data.get("below_bedrock_layer")
    face_mask = data.get("blocked_bedrock_face")
    expected_layers = [
        center > bedrock_depth or close(center, bedrock_depth) for center in centers
    ]
    expected_faces = [depth > bedrock_depth or close(depth, bedrock_depth) for depth in faces]
    if layer_mask != expected_layers or face_mask != expected_faces:
        raise ValueError(f"{site}: bedrock mask does not match geometry")
    return layer_count, face_count, thickness, layer_mask, face_mask


def require_exact_zero(matrix, mask, label):
    if any(value != 0.0 for row in matrix for value, masked in zip(row, mask) if masked):
        raise ValueError(f"{label} is nonzero below bedrock")


def validate_profile_reductions(
    site,
    daily,
    monthly,
    annual,
    daily_stock,
    daily_flux,
    layer_count,
    face_count,
    thickness,
    layer_mask,
    face_mask,
):
    daily_pool = require_matrix_table(
        daily.get("end_depth_pool_kgC_m3"),
        DEPTH_POOLS,
        365,
        layer_count,
        f"{site} daily depth pool",
    )
    daily_surface = require_series_table(
        daily.get("surface_litter_input_kgC_m2"),
        LITTER_INPUTS,
        365,
        f"{site} daily surface litter input",
    )
    daily_mapped = require_matrix_table(
        daily.get("mapped_litter_input_kgC_m3"),
        LITTER_INPUTS,
        365,
        layer_count,
        f"{site} daily mapped litter input",
    )
    daily_environment = require_matrix_table(
        daily.get("decomposition_environment"),
        DECOMPOSITION_ENVIRONMENT,
        365,
        layer_count,
        f"{site} daily decomposition environment",
    )
    daily_diffusivity = require_finite_matrix(
        daily.get("face_diffusivity_m2_s"),
        365,
        face_count,
        f"{site} daily face diffusivity",
    )
    for name in DEPTH_POOLS:
        require_exact_zero(daily_pool[name], layer_mask, f"{site} {name}")
        for day, row in enumerate(daily_pool[name]):
            integrated = sum(value * dz for value, dz in zip(row, thickness))
            if not close(integrated, daily_stock[name][day]):
                raise ValueError(
                    f"{site}: depth-resolved {name} does not integrate to areal stock"
                )
    for name in LITTER_INPUTS:
        require_exact_zero(daily_mapped[name], layer_mask, f"{site} mapped {name}")
    require_exact_zero(
        daily_environment["decomposition_rate_s_1"],
        layer_mask,
        f"{site} decomposition rate",
    )
    require_exact_zero(daily_diffusivity, face_mask, f"{site} face diffusivity")
    for day in range(365):
        for name in LITTER_INPUTS:
            mapped_surface = sum(
                daily_mapped[name][day][layer] * thickness[layer]
                for layer in range(layer_count)
            )
            if not close(mapped_surface, daily_surface[name][day]):
                raise ValueError(
                    f"{site}: mapped {name} does not close against its surface input"
                )
        supplied = sum(daily_surface[name][day] for name in LITTER_INPUTS)
        expected = sum(
            daily_flux[name][day]
            for name in ("leaf_litter", "wood_litter", "fine_root_litter")
        )
        if not close(supplied, expected):
            raise ValueError(f"{site}: mapped litter does not conserve the daily litter input")

    monthly_pool = require_matrix_table(
        monthly.get("end_depth_pool_kgC_m3"),
        DEPTH_POOLS,
        12,
        layer_count,
        f"{site} monthly depth pool",
    )
    monthly_surface = require_series_table(
        monthly.get("surface_litter_input_kgC_m2"),
        LITTER_INPUTS,
        12,
        f"{site} monthly surface litter input",
    )
    monthly_mapped = require_matrix_table(
        monthly.get("mapped_litter_input_kgC_m3"),
        LITTER_INPUTS,
        12,
        layer_count,
        f"{site} monthly mapped litter input",
    )
    monthly_environment = require_matrix_table(
        monthly.get("decomposition_environment"),
        DECOMPOSITION_ENVIRONMENT,
        12,
        layer_count,
        f"{site} monthly decomposition environment",
    )
    monthly_diffusivity = require_finite_matrix(
        monthly.get("face_diffusivity_m2_s"), 12, face_count, f"{site} monthly face diffusivity"
    )
    first_days = monthly["first_day"]
    last_days = monthly["last_day"]
    for month, (first, last) in enumerate(zip(first_days, last_days)):
        start = first - 1
        stop = last
        for name in DEPTH_POOLS:
            if not vector_close(monthly_pool[name][month], daily_pool[name][last - 1]):
                raise ValueError(f"{site}: monthly {name} is not the end-of-period profile")
        for name in LITTER_INPUTS:
            if not close(monthly_surface[name][month], sum(daily_surface[name][start:stop])):
                raise ValueError(f"{site}: monthly surface {name} does not sum daily input")
            mapped_sum = sum_rows(daily_mapped[name][start:stop])
            if not vector_close(monthly_mapped[name][month], mapped_sum):
                raise ValueError(f"{site}: monthly mapped {name} does not sum daily input")
        for name in DECOMPOSITION_ENVIRONMENT:
            environment_mean = mean_rows(daily_environment[name][start:stop])
            if not vector_close(monthly_environment[name][month], environment_mean):
                raise ValueError(f"{site}: monthly {name} is not the daily mean")
        if not vector_close(monthly_diffusivity[month], mean_rows(daily_diffusivity[start:stop])):
            raise ValueError(f"{site}: monthly face diffusivity is not the daily mean")

    annual_pool = require_matrix_table(
        annual.get("end_depth_pool_kgC_m3"),
        DEPTH_POOLS,
        1,
        layer_count,
        f"{site} annual depth pool",
    )
    annual_surface = require_series_table(
        annual.get("surface_litter_input_kgC_m2"),
        LITTER_INPUTS,
        1,
        f"{site} annual surface litter input",
    )
    annual_mapped = require_matrix_table(
        annual.get("mapped_litter_input_kgC_m3"),
        LITTER_INPUTS,
        1,
        layer_count,
        f"{site} annual mapped litter input",
    )
    annual_environment = require_matrix_table(
        annual.get("decomposition_environment"),
        DECOMPOSITION_ENVIRONMENT,
        1,
        layer_count,
        f"{site} annual decomposition environment",
    )
    annual_diffusivity = require_finite_matrix(
        annual.get("face_diffusivity_m2_s"), 1, face_count, f"{site} annual face diffusivity"
    )
    for name in DEPTH_POOLS:
        if not vector_close(annual_pool[name][0], daily_pool[name][-1]):
            raise ValueError(f"{site}: annual {name} is not the end-of-year profile")
    for name in LITTER_INPUTS:
        if not close(annual_surface[name][0], sum(daily_surface[name])):
            raise ValueError(f"{site}: annual surface {name} does not sum daily input")
        if not vector_close(annual_mapped[name][0], sum_rows(daily_mapped[name])):
            raise ValueError(f"{site}: annual mapped {name} does not sum daily input")
    for name in DECOMPOSITION_ENVIRONMENT:
        if not vector_close(annual_environment[name][0], mean_rows(daily_environment[name])):
            raise ValueError(f"{site}: annual {name} is not the daily mean")
    if not vector_close(annual_diffusivity[0], mean_rows(daily_diffusivity)):
        raise ValueError(f"{site}: annual face diffusivity is not the daily mean")


def validate_diagnostics(path, site, phase, year, config):
    data = load_json(path)
    if (
        data.get("schema") != DIAGNOSTIC_SCHEMA
        or data.get("site") != site
        or data.get("phase") != phase
        or data.get("year_index") != year
        or data.get("calendar") != "365_day"
    ):
        raise ValueError(f"{site}: diagnostic identity changed")
    state_invariants = validate_hydrology_invariants(
        data.get("per_step_hydrology_invariants"), site, config
    )
    layer_count, face_count, thickness, layer_mask, face_mask = validate_geometry(
        data.get("geometry"), site
    )
    local_phase_change = validate_local_phase_change(
        data.get("local_phase_change"), site, config, layer_count
    )
    daily = data.get("daily", {})
    if daily.get("day") != list(range(1, 366)):
        raise ValueError(f"{site}: daily chronology is incomplete")
    daily_stock = require_series_table(
        daily.get("end_stock_kgC_m2"), STOCKS, 365, f"{site} daily stock"
    )
    daily_flux = require_series_table(
        daily.get("flux_kgC_m2"), FLUXES, 365, f"{site} daily flux"
    )
    daily_budget = require_series_table(
        daily.get("budget_residual_kgC_m2"), BUDGETS, 365, f"{site} daily budget"
    )
    active_fields = (
        "active_layer_depth_m",
        "current_year_maximum_active_layer_depth_m",
        "previous_year_maximum_active_layer_depth_m",
        "minimum_pool_kgC_m3",
    )
    daily_active = {
        name: require_finite_vector(daily.get(name), 365, f"{site} daily {name}")
        for name in active_fields
    }
    nonnegative_tolerance = config["quality_criteria"][
        "minimum_pool_tolerance_kgC_m3"
    ]
    if min(daily_active["minimum_pool_kgC_m3"]) < nonnegative_tolerance:
        raise ValueError(f"{site}: negative carbon pool exceeds tolerance")
    daily_budget_tolerance = config["quality_criteria"][
        "daily_budget_absolute_tolerance_kgC_m2"
    ]
    if max(abs(value) for values in daily_budget.values() for value in values) > daily_budget_tolerance:
        raise ValueError(f"{site}: daily budget residual exceeds tolerance")

    monthly = data.get("monthly", {})
    if monthly.get("month") != list(range(1, 13)):
        raise ValueError(f"{site}: monthly chronology is incomplete")
    first_days = []
    last_days = []
    day = 1
    for length in MONTH_LENGTHS:
        first_days.append(day)
        last_days.append(day + length - 1)
        day += length
    if monthly.get("first_day") != first_days or monthly.get("last_day") != last_days:
        raise ValueError(f"{site}: monthly bounds changed")
    monthly_stock = require_series_table(
        monthly.get("end_stock_kgC_m2"), STOCKS, 12, f"{site} monthly stock"
    )
    monthly_flux = require_series_table(
        monthly.get("flux_kgC_m2"), FLUXES, 12, f"{site} monthly flux"
    )
    monthly_budget = require_series_table(
        monthly.get("budget_residual_kgC_m2"), BUDGETS, 12, f"{site} monthly budget"
    )
    monthly_active = {
        name: require_finite_vector(monthly.get(name), 12, f"{site} monthly {name}")
        for name in active_fields
    }
    for month, (first, last) in enumerate(zip(first_days, last_days)):
        start = first - 1
        stop = last
        for name in STOCKS:
            if not close(monthly_stock[name][month], daily_stock[name][last - 1]):
                raise ValueError(f"{site}: monthly end stock does not match daily output")
        for names, daily_values, monthly_values in (
            (FLUXES, daily_flux, monthly_flux),
            (BUDGETS, daily_budget, monthly_budget),
        ):
            for name in names:
                if not close(monthly_values[name][month], sum(daily_values[name][start:stop])):
                    raise ValueError(f"{site}: monthly {name} does not aggregate daily output")
        for name in active_fields:
            reducer = min if name == "minimum_pool_kgC_m3" else max
            if not close(monthly_active[name][month], reducer(daily_active[name][start:stop])):
                raise ValueError(f"{site}: monthly {name} does not aggregate daily output")

    annual = data.get("annual", {})
    annual_stock = annual.get("end_stock_kgC_m2", {})
    annual_flux = annual.get("flux_kgC_m2", {})
    annual_budget = annual.get("budget_residual_kgC_m2", {})
    if set(annual_stock) != set(STOCKS) or set(annual_flux) != set(FLUXES):
        raise ValueError(f"{site}: annual stock or flux fields changed")
    if set(annual_budget) != set(BUDGETS):
        raise ValueError(f"{site}: annual budget fields changed")
    for name in STOCKS:
        if not close(float(annual_stock[name]), daily_stock[name][-1]):
            raise ValueError(f"{site}: annual end stock differs from daily output")
    for names, daily_values, annual_values in (
        (FLUXES, daily_flux, annual_flux),
        (BUDGETS, daily_budget, annual_budget),
    ):
        for name in names:
            if not close(float(annual_values[name]), sum(daily_values[name])):
                raise ValueError(f"{site}: annual {name} differs from daily output")
    annual_budget_tolerance = config["quality_criteria"][
        "annual_budget_absolute_tolerance_kgC_m2"
    ]
    if max(abs(float(value)) for value in annual_budget.values()) > annual_budget_tolerance:
        raise ValueError(f"{site}: annual budget residual exceeds tolerance")
    expected_active = {
        "maximum_active_layer_depth_m": max(daily_active["active_layer_depth_m"]),
        "end_current_year_maximum_active_layer_depth_m": daily_active[
            "current_year_maximum_active_layer_depth_m"
        ][-1],
        "end_previous_year_maximum_active_layer_depth_m": daily_active[
            "previous_year_maximum_active_layer_depth_m"
        ][-1],
        "minimum_pool_kgC_m3": min(daily_active["minimum_pool_kgC_m3"]),
    }
    for name, value in expected_active.items():
        if not close(float(annual.get(name, math.nan)), value):
            raise ValueError(f"{site}: annual {name} differs from daily output")
    validate_profile_reductions(
        site,
        daily,
        monthly,
        annual,
        daily_stock,
        daily_flux,
        layer_count,
        face_count,
        thickness,
        layer_mask,
        face_mask,
    )
    return {
        "site": site,
        "end_stock_kgC_m2": {name: float(annual_stock[name]) for name in STOCKS},
        "flux_kgC_m2": {name: float(annual_flux[name]) for name in FLUXES},
        "per_step_hydrology_invariants": state_invariants,
        "local_phase_change": local_phase_change,
    }


def validate_config(path):
    config = load_json(path)
    if config.get("schema") != CONFIG_SCHEMA or config.get("calendar") != "365_day":
        raise ValueError("unexpected relaxation configuration")
    if tuple(config.get("site_order", ())) != SITES:
        raise ValueError("relaxation site order changed")
    initial_time = config.get("initial_time_seconds")
    if (
        not isinstance(initial_time, int)
        or initial_time < 0
        or initial_time % YEAR_SECONDS != 0
    ):
        raise ValueError("initial time must be an exact no-leap year boundary")
    policy = config.get("relaxation_policy", {})
    if policy.get("initial_years") != 10:
        raise ValueError("relaxation must begin with a complete decade")
    maximum = policy.get("maximum_years")
    consecutive = policy.get("consecutive_converged_years")
    if not isinstance(maximum, int) or maximum < 10:
        raise ValueError("maximum relaxation years must be at least ten")
    if not isinstance(consecutive, int) or consecutive < 1 or consecutive >= maximum:
        raise ValueError("consecutive convergence window is invalid")
    for name in (
        "stock_relative_drift_threshold",
        "flux_relative_drift_threshold",
        "relative_scale_floor",
    ):
        value = policy.get(name)
        if not isinstance(value, (int, float)) or not 0 < value < 1:
            raise ValueError(f"invalid relaxation criterion: {name}")
    quality = config.get("quality_criteria", {})
    for name in (
        "minimum_pool_tolerance_kgC_m3",
        "daily_budget_absolute_tolerance_kgC_m2",
        "annual_budget_absolute_tolerance_kgC_m2",
    ):
        value = quality.get(name)
        if not isinstance(value, (int, float)) or not math.isfinite(value):
            raise ValueError(f"invalid quality criterion: {name}")
    if quality["minimum_pool_tolerance_kgC_m3"] > 0:
        raise ValueError("minimum-pool tolerance must be nonpositive")
    if quality["daily_budget_absolute_tolerance_kgC_m2"] <= 0 or quality[
        "annual_budget_absolute_tolerance_kgC_m2"
    ] <= 0:
        raise ValueError("budget tolerances must be positive")
    if config.get("model_policy") != MODEL_POLICY:
        raise ValueError("native continuous model policy changed")
    if config.get("active_layer_policy") != ACTIVE_LAYER_POLICY:
        raise ValueError("native active-layer policy changed")
    if config.get("scientific_policy") != SCIENTIFIC_POLICY:
        raise ValueError("native scientific policy changed")
    if config.get("local_phase_change_policy") != LOCAL_PHASE_CHANGE_POLICY:
        raise ValueError("native local phase-change policy changed")
    if not isinstance(config.get("production_timestep_selected"), bool):
        raise ValueError("production timestep selection must be boolean")
    validate_time_stepping(config)
    base = os.path.dirname(os.path.abspath(path))
    annual_path = checked_artifact(base, config.get("annual_hybrid_evidence"), "annual hybrid report")
    annual_report = validate_annual_evidence(
        annual_path, config["annual_hybrid_evidence"]["sha256"]
    )
    initial_restart = checked_artifact(base, config.get("initial_restart_bundle"), "initial restart bundle")
    forcing = checked_artifact(
        base, config.get("forcing_cycle_manifest"), "forcing-cycle manifest"
    )
    versioned = validate_precipitation_sign_config(
        config, base, forcing, initial_restart
    )
    restart_bundle = validate_restart_bundle(
        initial_restart,
        config["initial_restart_bundle"]["sha256"],
        initial_time,
        expected_schema=(
            RESTART_SCHEMA if versioned is None else versioned["restart_schema"]
        ),
    )
    validate_forcing_evidence(
        forcing,
        annual_report,
        expected_schema=(
            FORCING_SCHEMA if versioned is None else versioned["forcing_schema"]
        ),
        expected_precipitation_receipt=(
            None if versioned is None else versioned["precipitation_receipt"]
        ),
        expected_site_provider=(
            None if versioned is None else versioned["site_provider"]
        ),
    )
    validate_initialization_receipt(restart_bundle, sha256(forcing))
    return config, base, annual_path, initial_restart, forcing


def validate_year_manifest(
    path,
    config_path,
    config,
    phase,
    year,
    input_sha,
    annual_sha,
    forcing_sha,
    start_time,
    initialization_receipt,
):
    manifest = load_json(path)
    expected = {
        "schema": YEAR_SCHEMA,
        "phase": phase,
        "year_index": year,
        "calendar": "365_day",
        "day_count": 365,
        "source_config_sha256": sha256(config_path),
        "annual_hybrid_report_sha256": annual_sha,
        "forcing_cycle_manifest_sha256": forcing_sha,
        "input_restart_bundle_sha256": input_sha,
        "start_time_seconds": start_time,
        "end_time_seconds": start_time + YEAR_SECONDS,
        "model_policy": MODEL_POLICY,
        "active_layer_policy": ACTIVE_LAYER_POLICY,
        "scientific_policy": SCIENTIFIC_POLICY,
        "time_stepping": config["time_stepping"],
        "hydrology_invariant_policy": HYDROLOGY_INVARIANT_POLICY,
        "local_phase_change_policy": LOCAL_PHASE_CHANGE_POLICY,
        "production_timestep_selected": config["production_timestep_selected"],
    }
    for key, value in expected.items():
        if manifest.get(key) != value:
            raise ValueError(f"year manifest {key} changed")
    base = os.path.dirname(path)
    provenance_path = checked_artifact(
        base, manifest.get("runner_provenance"), "native runner provenance"
    )
    provenance = load_json(provenance_path)
    if provenance.get("schema") != PROVENANCE_SCHEMA:
        raise ValueError("unexpected native runner provenance schema")
    for key in (
        "runner_source",
        "site_provider",
        "climaland_revision",
        "julia_version",
    ):
        if not isinstance(provenance.get(key), str) or not provenance[key].strip():
            raise ValueError(f"native runner provenance omits {key}")
    require_sha(provenance.get("runner_source_sha256"), "native runner source")
    require_sha(provenance.get("site_provider_sha256"), "native site provider source")
    validate_runner_source_state(base, provenance)
    if provenance.get("model_policy") != MODEL_POLICY:
        raise ValueError("runner model provenance changed")
    if provenance.get("active_layer_policy") != ACTIVE_LAYER_POLICY:
        raise ValueError("runner active-layer provenance changed")
    if provenance.get("scientific_policy") != SCIENTIFIC_POLICY:
        raise ValueError("runner scientific policy changed")
    if provenance.get("time_stepping") != config["time_stepping"]:
        raise ValueError("runner time-stepping provenance changed")
    if provenance.get("hydrology_invariant_policy") != HYDROLOGY_INVARIANT_POLICY:
        raise ValueError("runner hydrology invariant policy changed")
    if provenance.get("local_phase_change_policy") != LOCAL_PHASE_CHANGE_POLICY:
        raise ValueError("runner local phase-change policy changed")
    if provenance.get("production_timestep_selected") is not True:
        raise ValueError("runner production timestep selection changed")
    if provenance.get("initialization_receipt") != initialization_receipt:
        raise ValueError("runner initialization receipt changed")
    output = checked_artifact(base, manifest.get("output_restart_bundle"), "output restart bundle")
    output_bundle = validate_restart_bundle(
        output,
        manifest["output_restart_bundle"]["sha256"],
        start_time + YEAR_SECONDS,
    )
    if output_bundle.get("initialization_receipt") != initialization_receipt:
        raise ValueError("output restart initialization receipt changed")
    diagnostic_entries = manifest.get("site_diagnostics", [])
    if [entry.get("site") for entry in diagnostic_entries] != list(SITES):
        raise ValueError("year diagnostics are incomplete")
    summaries = []
    for entry in diagnostic_entries:
        diagnostic = checked_artifact(base, entry, f"{entry.get('site')} diagnostics")
        summaries.append(validate_diagnostics(diagnostic, entry["site"], phase, year, config))
    return manifest, output, summaries


def relative_drift(current, previous, floor):
    return abs(current - previous) / max(abs(current), abs(previous), floor)


def drift_report(previous, current, from_year, to_year, policy):
    floor = policy["relative_scale_floor"]
    worst = {"stock": None, "flux": None}
    site_rows = []
    for previous_site, current_site in zip(previous, current):
        if previous_site["site"] != current_site["site"]:
            raise ValueError("annual drift site order changed")
        site_row = {
            "site": current_site["site"],
            "stock_relative_drift": {},
            "flux_relative_drift": {},
        }
        for category, key, names in (
            ("stock", "end_stock_kgC_m2", STOCKS),
            ("flux", "flux_kgC_m2", FLUXES),
        ):
            for name in names:
                before = previous_site[key][name]
                after = current_site[key][name]
                value = relative_drift(after, before, floor)
                site_row[f"{category}_relative_drift"][name] = value
                if worst[category] is None or value > worst[category]["relative_drift"]:
                    worst[category] = {
                        "site": current_site["site"],
                        "quantity": name,
                        "previous": before,
                        "current": after,
                        "relative_drift": value,
                    }
        site_rows.append(site_row)
    accepted = (
        worst["stock"]["relative_drift"] <= policy["stock_relative_drift_threshold"]
        and worst["flux"]["relative_drift"] <= policy["flux_relative_drift_threshold"]
    )
    return {
        "schema": DRIFT_SCHEMA,
        "from_relaxation_year": from_year,
        "to_relaxation_year": to_year,
        "accepted_transition": accepted,
        "criterion": {
            "stock_relative_drift_threshold": policy["stock_relative_drift_threshold"],
            "flux_relative_drift_threshold": policy["flux_relative_drift_threshold"],
            "relative_scale_floor": floor,
        },
        "worst_stock": worst["stock"],
        "worst_flux": worst["flux"],
        "site": site_rows,
    }


def run_year(runner, config_path, output, phase, year, input_path, input_sha, start_time):
    os.makedirs(output, exist_ok=True)
    command = list(runner) + [
        "--config", os.path.abspath(config_path),
        "--phase", phase,
        "--year", str(year),
        "--input-restart", os.path.abspath(input_path),
        "--input-restart-sha256", input_sha,
        "--start-time-seconds", str(start_time),
        "--output", os.path.abspath(output),
    ]
    completed = subprocess.run(command, text=True, capture_output=True)
    if completed.returncode:
        detail = completed.stderr.strip() or completed.stdout.strip()
        raise ValueError(f"native year runner failed: {detail}")


def preserve_restart(source_bundle, destination):
    os.makedirs(destination, exist_ok=True)
    bundle = load_json(source_bundle)
    source_base = os.path.dirname(source_bundle)
    for entry in bundle["site_restart"]:
        source = resolve(source_base, entry["path"])
        target = os.path.join(destination, entry["path"])
        os.makedirs(os.path.dirname(target), exist_ok=True)
        if os.path.exists(target):
            if sha256(target) != entry["sha256"]:
                raise ValueError("preserved restart artifact changed")
        else:
            shutil.copyfile(source, target)
    target_bundle = os.path.join(destination, os.path.basename(source_bundle))
    if os.path.exists(target_bundle):
        if sha256(target_bundle) != sha256(source_bundle):
            raise ValueError("preserved restart bundle changed")
    else:
        shutil.copyfile(source_bundle, target_bundle)
    if sha256(target_bundle) != sha256(source_bundle):
        raise ValueError("preserved restart checksum changed during copy")
    validate_restart_bundle(target_bundle, sha256(source_bundle), bundle["time_seconds"])
    return target_bundle


def incomplete_report(
    config_path,
    config,
    annual_path,
    forcing_path,
    years,
    reason,
    initialization_receipt,
):
    return {
        "schema": REPORT_SCHEMA,
        "issue": 93,
        "accepted": False,
        "status": "not_converged",
        "reason": reason,
        "config_sha256": sha256(config_path),
        "annual_hybrid_report_sha256": sha256(annual_path),
        "forcing_cycle_manifest_sha256": sha256(forcing_path),
        "relaxation_policy": config["relaxation_policy"],
        "initial_time_seconds": config["initial_time_seconds"],
        "relaxation_years": years,
        "claims": CLAIMS,
        "model_policy": MODEL_POLICY,
        "active_layer_policy": ACTIVE_LAYER_POLICY,
        "scientific_policy": SCIENTIFIC_POLICY,
        "time_stepping": config["time_stepping"],
        "initialization_receipt": initialization_receipt,
        "hydrology_invariant_policy": HYDROLOGY_INVARIANT_POLICY,
        "local_phase_change_policy": LOCAL_PHASE_CHANGE_POLICY,
        "production_timestep_selected": config["production_timestep_selected"],
        "production_year": None,
    }


def run_workflow(config_path, output, runner):
    config_path = os.path.abspath(config_path)
    output = os.path.abspath(output)
    config, _, annual_path, current_restart, forcing_path = validate_config(config_path)
    if config["production_timestep_selected"] is not True:
        raise ValueError("production timestep is not selected")
    os.makedirs(output, exist_ok=True)
    current_sha = sha256(current_restart)
    initialization_receipt = load_json(current_restart)["initialization_receipt"]
    previous_summaries = None
    transitions = []
    year_records = []
    convergence_year = None
    policy = config["relaxation_policy"]
    initial_time = config["initial_time_seconds"]
    for year in range(1, policy["maximum_years"] + 1):
        year_directory = os.path.join(output, "relaxation", f"year_{year:03d}")
        year_manifest = os.path.join(year_directory, "year_manifest.json")
        start_time = initial_time + (year - 1) * YEAR_SECONDS
        if not os.path.isfile(year_manifest):
            run_year(runner, config_path, year_directory, "relaxation", year, current_restart, current_sha, start_time)
        manifest, next_restart, summaries = validate_year_manifest(
            year_manifest,
            config_path,
            config,
            "relaxation",
            year,
            current_sha,
            sha256(annual_path),
            sha256(forcing_path),
            start_time,
            initialization_receipt,
        )
        record = {
            "year": year,
            "year_manifest": os.path.relpath(year_manifest, output),
            "year_manifest_sha256": sha256(year_manifest),
            "output_restart_bundle_sha256": manifest["output_restart_bundle"]["sha256"],
            "per_step_hydrology_invariants": {
                summary["site"]: summary["per_step_hydrology_invariants"]
                for summary in summaries
            },
        }
        if previous_summaries is not None:
            drift = drift_report(previous_summaries, summaries, year - 1, year, policy)
            drift_path = os.path.join(year_directory, "annual_drift_report.json")
            write_json(drift_path, drift)
            record["annual_drift_report"] = os.path.relpath(drift_path, output)
            record["annual_drift_report_sha256"] = sha256(drift_path)
            transitions.append(drift["accepted_transition"])
        year_records.append(record)
        previous_summaries = summaries
        current_restart = next_restart
        current_sha = sha256(next_restart)
        required = policy["consecutive_converged_years"]
        if year >= policy["initial_years"] and len(transitions) >= required and all(transitions[-required:]):
            convergence_year = year
            break
    if convergence_year is None:
        report = incomplete_report(
            config_path,
            config,
            annual_path,
            forcing_path,
            year_records,
            "maximum relaxation years reached before the declared drift criterion passed",
            initialization_receipt,
        )
        write_json(os.path.join(output, "relaxation_workflow_report.json"), report)
        raise ValueError(report["reason"])

    preserved = preserve_restart(current_restart, os.path.join(output, "accepted_relaxation_restart"))
    preserved_sha = sha256(preserved)
    production_directory = os.path.join(output, "production", "year_001")
    production_manifest = os.path.join(production_directory, "year_manifest.json")
    production_start = initial_time + convergence_year * YEAR_SECONDS
    if not os.path.isfile(production_manifest):
        run_year(runner, config_path, production_directory, "production", 1, preserved, preserved_sha, production_start)
    _, _, production_summaries = validate_year_manifest(
        production_manifest,
        config_path,
        config,
        "production",
        1,
        preserved_sha,
        sha256(annual_path),
        sha256(forcing_path),
        production_start,
        initialization_receipt,
    )
    report = {
        "schema": REPORT_SCHEMA,
        "issue": 93,
        "accepted": True,
        "status": "production_complete",
        "config_sha256": sha256(config_path),
        "annual_hybrid_report": os.path.abspath(annual_path),
        "annual_hybrid_report_sha256": sha256(annual_path),
        "forcing_cycle_manifest_sha256": sha256(forcing_path),
        "relaxation_policy": policy,
        "initial_time_seconds": initial_time,
        "convergence_year": convergence_year,
        "relaxation_years": year_records,
        "accepted_relaxation_restart": os.path.relpath(preserved, output),
        "accepted_relaxation_restart_sha256": preserved_sha,
        "production_year": {
            "year_manifest": os.path.relpath(production_manifest, output),
            "year_manifest_sha256": sha256(production_manifest),
            "excluded_from_convergence": True,
            "per_step_hydrology_invariants": {
                summary["site"]: summary["per_step_hydrology_invariants"]
                for summary in production_summaries
            },
        },
        "claims": CLAIMS,
        "model_policy": MODEL_POLICY,
        "active_layer_policy": ACTIVE_LAYER_POLICY,
        "scientific_policy": SCIENTIFIC_POLICY,
        "time_stepping": config["time_stepping"],
        "initialization_receipt": initialization_receipt,
        "hydrology_invariant_policy": HYDROLOGY_INVARIANT_POLICY,
        "local_phase_change_policy": LOCAL_PHASE_CHANGE_POLICY,
        "production_timestep_selected": config["production_timestep_selected"],
    }
    write_json(os.path.join(output, "relaxation_workflow_report.json"), report)
    return report


def validate_output(config_path, output):
    config_path = os.path.abspath(config_path)
    output = os.path.abspath(output)
    config, _, annual_path, initial_restart, forcing_path = validate_config(config_path)
    report_path = os.path.join(output, "relaxation_workflow_report.json")
    report = load_json(report_path)
    if report.get("schema") != REPORT_SCHEMA or report.get("accepted") is not True:
        raise ValueError("relaxation workflow is not accepted")
    if report.get("config_sha256") != sha256(config_path):
        raise ValueError("relaxation report configuration changed")
    if report.get("initial_time_seconds") != config["initial_time_seconds"]:
        raise ValueError("relaxation report initial time changed")
    if report.get("claims") != CLAIMS or report.get("model_policy") != MODEL_POLICY:
        raise ValueError("relaxation claim or model boundary changed")
    if report.get("active_layer_policy") != ACTIVE_LAYER_POLICY:
        raise ValueError("relaxation active-layer boundary changed")
    if report.get("scientific_policy") != SCIENTIFIC_POLICY:
        raise ValueError("relaxation scientific boundary changed")
    if report.get("time_stepping") != config["time_stepping"]:
        raise ValueError("relaxation time-stepping boundary changed")
    initialization_receipt = load_json(initial_restart)["initialization_receipt"]
    if report.get("initialization_receipt") != initialization_receipt:
        raise ValueError("relaxation initialization receipt changed")
    if report.get("hydrology_invariant_policy") != HYDROLOGY_INVARIANT_POLICY:
        raise ValueError("relaxation hydrology invariant policy changed")
    if report.get("local_phase_change_policy") != LOCAL_PHASE_CHANGE_POLICY:
        raise ValueError("relaxation local phase-change policy changed")
    if report.get("production_timestep_selected") is not True:
        raise ValueError("relaxation production timestep selection changed")
    current_sha = sha256(initial_restart)
    initial_time = config["initial_time_seconds"]
    previous = None
    transitions = []
    years = report.get("relaxation_years", [])
    for expected_year, record in enumerate(years, start=1):
        if record.get("year") != expected_year:
            raise ValueError("relaxation year sequence changed")
        manifest_path = resolve(output, record.get("year_manifest"))
        if sha256(manifest_path) != record.get("year_manifest_sha256"):
            raise ValueError("relaxation year manifest checksum mismatch")
        _, restart, summaries = validate_year_manifest(
            manifest_path,
            config_path,
            config,
            "relaxation",
            expected_year,
            current_sha,
            sha256(annual_path),
            sha256(forcing_path),
            initial_time + (expected_year - 1) * YEAR_SECONDS,
            initialization_receipt,
        )
        expected_invariants = {
            summary["site"]: summary["per_step_hydrology_invariants"]
            for summary in summaries
        }
        if record.get("per_step_hydrology_invariants") != expected_invariants:
            raise ValueError("relaxation hydrology invariant summary changed")
        if previous is not None:
            calculated = drift_report(previous, summaries, expected_year - 1, expected_year, config["relaxation_policy"])
            drift_path = resolve(output, record.get("annual_drift_report"))
            if sha256(drift_path) != record.get("annual_drift_report_sha256") or load_json(drift_path) != calculated:
                raise ValueError("annual drift report is stale or changed")
            transitions.append(calculated["accepted_transition"])
        previous = summaries
        current_sha = sha256(restart)
    convergence_year = report.get("convergence_year")
    required = config["relaxation_policy"]["consecutive_converged_years"]
    if convergence_year != len(years) or convergence_year < 10 or not all(transitions[-required:]):
        raise ValueError("recorded convergence does not satisfy the declared criterion")
    preserved = resolve(output, report.get("accepted_relaxation_restart"))
    if sha256(preserved) != report.get("accepted_relaxation_restart_sha256") or sha256(preserved) != current_sha:
        raise ValueError("accepted relaxation restart checksum changed")
    validate_restart_bundle(
        preserved,
        current_sha,
        initial_time + convergence_year * YEAR_SECONDS,
    )
    production = report.get("production_year", {})
    if production.get("excluded_from_convergence") is not True:
        raise ValueError("production year entered the convergence decision")
    production_manifest = resolve(output, production.get("year_manifest"))
    if sha256(production_manifest) != production.get("year_manifest_sha256"):
        raise ValueError("production manifest checksum changed")
    _, _, production_summaries = validate_year_manifest(
        production_manifest,
        config_path,
        config,
        "production",
        1,
        current_sha,
        sha256(annual_path),
        sha256(forcing_path),
        initial_time + convergence_year * YEAR_SECONDS,
        initialization_receipt,
    )
    expected_production_invariants = {
        summary["site"]: summary["per_step_hydrology_invariants"]
        for summary in production_summaries
    }
    if (
        production.get("per_step_hydrology_invariants")
        != expected_production_invariants
    ):
        raise ValueError("production hydrology invariant summary changed")
    return report


def main():
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)
    validate_config_parser = subparsers.add_parser("validate-config")
    validate_config_parser.add_argument("config")
    run_parser = subparsers.add_parser("run")
    run_parser.add_argument("config")
    run_parser.add_argument("output")
    run_parser.add_argument("--runner", nargs=argparse.REMAINDER, required=True)
    validate_parser = subparsers.add_parser("validate")
    validate_parser.add_argument("config")
    validate_parser.add_argument("output")
    args = parser.parse_args()
    try:
        if args.command == "validate-config":
            validate_config(args.config)
            print("native relaxation configuration accepted")
        elif args.command == "run":
            if not args.runner:
                raise ValueError("a native year runner command is required")
            report = run_workflow(args.config, args.output, args.runner)
            print(json.dumps({"accepted": report["accepted"], "convergence_year": report["convergence_year"]}))
        else:
            validate_output(args.config, args.output)
            print("native relaxation and production workflow accepted")
    except (KeyError, OSError, TypeError, ValueError, tomllib.TOMLDecodeError) as error:
        print(f"native relaxation workflow failed closed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
