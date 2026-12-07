#!/bin/sh
# Shared external paths for biogeochemical testbed validation on chemfarm2020.

: "${BIOGEOCHEM_TESTBED_SOURCE:=/work/yinonmb/biogeochem_testbed}"
: "${BIOGEOCHEM_TESTBED_DATA_DIR:=/work/yinonmb/climaland-reference/testbed-data}"
: "${BIOGEOCHEM_TESTBED_RUN_DIR:=/work/yinonmb/climaland-reference/testbed-runs}"

export BIOGEOCHEM_TESTBED_SOURCE
export BIOGEOCHEM_TESTBED_DATA_DIR
export BIOGEOCHEM_TESTBED_RUN_DIR
