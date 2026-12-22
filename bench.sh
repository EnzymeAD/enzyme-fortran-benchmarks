#!/bin/bash
# Run the Enzyme Fortran benchmarks and generate their LaTeX tables.
#
# Usage: bench.sh [list|check|time] [options] [benchmark ...]
#
# Subcommands (the same vocabulary as the MITgcm harness, mitgcm/harness/paper_runs.sh):
#   list    list the discovered benchmarks and exit
#   check   run the lit suite: build the dependencies and run every benchmark's
#           RUN/CHECK lines (cmake --build <build-dir> --target bench-enzyme-fortran)
#   time    run the benchmarks from their lit Output directories and write the
#           LaTeX tables (default)
#
# Options:
#   -r, --reps N        repetitions passed to each benchmark's in-code timer (default: 5)
#   -O, --opt-level OPT optimisation level for the fiats examples (default: -O3)
#   -b, --build-dir DIR CMake build directory (default: ./build)
#   -c, --cpu LIST      pin benchmark runs with taskset (default: BENCH_TASKSET)
#   -h, --help          show this help
#
# Positional arguments select benchmarks by substring match (e.g. "bratu").
# "time" always generates the tables.
#
# Environment: FIATS_PREFIX (Enzyme fiats checkout, default ./fiats-enzyme),
# EPOCHS (fiats epochs; default: each example's own, 200000 for addition and
# 10000 otherwise), FIATS_MAIN (reference checkout, default ./fiats-main), ENZYME_BINARY_DIR
# (default ../enzyme/build/flang/from_source), FLANG_CFG, FPM, BENCH_TASKSET,
# FIATS_LTO (LTO mode of the Enzyme fiats build, default thin: the ThinLTO
# pre-link pipeline does not vectorize or unroll, so Enzyme differentiates
# scalar loops at link time and they are vectorized after AD; full LTO's
# pre-link pipeline is the per-module O3 one).
#
# SUNDIALS and other lit benchmarks run from their lit Output directories. The
# fiats benchmarks are fpm examples run in FIATS_PREFIX (-flto=FIATS_LTO with the Enzyme
# Flang config) and FIATS_MAIN (plain). Timings always come from the Fortran
# code: each run appends a LaTeX row to a --table-file.

# NOTE: The Fiats benchmarks here make use of the fiats-bench branch of Enzyme

set -e

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUPER_REPO="$(dirname "${REPO_ROOT}")"

# Create a subdirectory for outputs that go in the paper
mkdir -p "${REPO_ROOT}/paper"

REPETITIONS=5
OPT_LEVEL="-O3"
BUILD_DIR="${REPO_ROOT}/build"
ACTION="time"
ACTION_SET=0
FILTERS=()
BENCH_TASKSET="${BENCH_TASKSET:-}"
FPM="${FPM:-fpm}"
FIATS_PREFIX="${FIATS_PREFIX:-${REPO_ROOT}/fiats-enzyme}"
FIATS_MAIN="${FIATS_MAIN:-${REPO_ROOT}/fiats-main}"
FIATS_LTO="${FIATS_LTO:-thin}"
ENZYME_BINARY_DIR="${ENZYME_BINARY_DIR:-${SUPER_REPO}/enzyme/build/flang/from_source}"
export LD="${LD:-$(command -v ld.lld)}"
FLANG_CFG="${FLANG_CFG:-$(ls "${ENZYME_BINARY_DIR}/Enzyme/FlangEnzyme-"*.cfg 2>/dev/null | head -n1 || true)}"

# Benchmarks in the order of their table rows.
TABLE_SUNDIALS_JF=(sundials/bratu_steady sundials/bratu_unsteady_matrix_free sundials/robertson_cvode_matrix_free)
TABLE_SUNDIALS_ASSEMBLED=(sundials/bratu_unsteady_assembled sundials/robertson_cvode_assembled)
# Fiats benchmark name -> "example|table label", in table row order.
FIATS_ORDER=(learn_addition learn_power_series learn_saturated_mixing_ratio)
declare -A FIATS_INFO=(
  [learn_addition]="learn-addition|Addition"
  [learn_power_series]="learn-power-series|Power series"
  [learn_saturated_mixing_ratio]="learn-saturated-mixing-ratio|Surrogate"
)

usage() { sed -n '2,/^$/p' "${BASH_SOURCE[0]}" | sed '$d'; }

while [ $# -gt 0 ]; do
  case "$1" in -?=* | --*=*) set -- "${1%%=*}" "${1#*=}" "${@:2}" ;; esac # split --opt=value
  case "$1" in
  -r | --reps)
    REPETITIONS="${2:?$1 requires a value}"
    shift 2
    ;;
  -O | --opt-level)
    OPT_LEVEL="${2:?$1 requires a value}"
    shift 2
    ;;
  -b | --build-dir)
    BUILD_DIR="${2:?$1 requires a value}"
    shift 2
    ;;
  -c | --cpu)
    BENCH_TASKSET="${2:?$1 requires a value}"
    shift 2
    ;;
  -l | --list)
    ACTION="list"
    ACTION_SET=1
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  --)
    shift
    FILTERS+=("$@")
    break
    ;;
  -*)
    echo "unknown option: $1" >&2
    usage >&2
    exit 1
    ;;
  *)
    if [ "${ACTION_SET}" -eq 0 ] && [[ "${1}" == list || "${1}" == check || "${1}" == time ]]; then
      ACTION="${1}"
      ACTION_SET=1
    else
      FILTERS+=("${1}")
    fi
    shift
    ;;
  esac
done

if [ "${ACTION}" = check ]; then
  cmake --build "${BUILD_DIR}" --target bench-enzyme-fortran
  exit $?
fi

# Benchmarking setup: disable address space layout randomization (ASLR) for
# the child process via setarch -R (the machine-wide kernel.randomize_va_space
# setting is untouched), resolve all dynamic symbols eagerly (LD_BIND_NOW=1) so
# no lazy-binding noise lands in timed regions, and optionally pin to a CPU
# list with taskset so the scheduler cannot migrate the process between cores.
unset ASL ASLR 2>/dev/null || true
export LD_BIND_NOW=1
run_bench() {
  local -a prefix=()
  command -v setarch >/dev/null 2>&1 && prefix+=(setarch -R)
  [ -n "${BENCH_TASKSET}" ] && command -v taskset >/dev/null 2>&1 && prefix+=(taskset -c "${BENCH_TASKSET}")
  "${prefix[@]}" "$@"
}

# Lit exec root: ${BUILD_DIR}/cases/cases/<group>/Output/<name>.f90.tmp2
EXEC_ROOT="${BUILD_DIR}/cases/cases"
if [ ! -d "${EXEC_ROOT}" ]; then
  echo "No benchmark outputs under ${EXEC_ROOT}; run the lit suite first (./bench.sh check, or RUN_TESTS=1 ./build.sh)." >&2
  exit 1
fi

# Discover "<group>/<name>" benchmarks from the lit Output dirs, plus the fiats
# examples from the source tree (found even if their lit test was skipped).
BENCHMARKS=()
while IFS= read -r script; do
  BENCHMARKS+=("$(basename "$(dirname "$(dirname "${script}")")")/$(basename "${script}" .f90.script)")
done < <(find "${EXEC_ROOT}" -name '*.f90.script' | sort)
for name in "${FIATS_ORDER[@]}"; do
  [[ " ${BENCHMARKS[*]} " == *" fiats/${name} "* ]] || BENCHMARKS+=("fiats/${name}")
done

selected() {
  [ ${#FILTERS[@]} -eq 0 ] && return 0
  local f
  for f in "${FILTERS[@]}"; do [[ "$1" == *"${f}"* ]] && return 0; done
  return 1
}

if [ "${ACTION}" = list ]; then
  for b in "${BENCHMARKS[@]}"; do selected "${b}" && echo "${b}"; done
  exit 0
fi

# Run one fiats example in a checkout (enzyme=1: -flto=FIATS_LTO with the Enzyme Flang
# config; 0: plain reference), appending its LaTeX row to the row file.
run_fpm() {
  local prefix="$1" example="$2" enzyme="$3" row_file="$4" flags="${OPT_LEVEL}"
  (
    cd "${prefix}"
    if [ "${enzyme}" = 1 ]; then
      flags+=" -flto=${FIATS_LTO} --config=${FLANG_CFG}" # also at compile time, for the FIR type annotations
      export FLANG_CFG FPM_LDFLAGS="--config=${FLANG_CFG} -flto=${FIATS_LTO}"
    fi
    # compile without LD_BIND_NOW: flang loads the Enzyme plugin, whose C API
    # references resolve lazily; only the timed run binds eagerly
    # (fpm build has no --example; it compiles all examples)
    env -u LD_BIND_NOW "${FPM}" build --compiler flang --flag "${flags}"
    run_bench "${FPM}" run --example "${example}" --compiler flang --flag "${flags}" -- \
      --output-file "$(mktemp -u /tmp/fiats-bench-XXXXXX).json" \
      --repetitions "${REPETITIONS}" ${EPOCHS:+--epochs "${EPOCHS}"} --table-file "${row_file}"
  )
}

# Time (seconds) from the "<label> & <time> \\" row in a file.
row_time() { awk -F'&' '{ gsub(/[ \t\\]/, "", $2); printf "%.1f", $2 }' "$1"; }

# Run a fiats benchmark in both checkouts and add a comparison row to FIATS_ROWS.
declare -A FIATS_ROWS=()
run_fiats() {
  local name="$1" example label enz ref row_file
  IFS='|' read -r example label <<<"${FIATS_INFO[${name}]:?no fiats runner for ${name}}"
  if [ -z "${FLANG_CFG}" ]; then
    echo "skipping fiats/${name}: no FlangEnzyme config under ${ENZYME_BINARY_DIR}" >&2
    return 1
  fi
  row_file="$(mktemp /tmp/fiats-rows-XXXXXX)"
  run_fpm "${FIATS_PREFIX}" "${example}" 1 "${row_file}" || {
    rm -f "${row_file}"
    echo "fiats/${name}: Enzyme run failed" >&2
    return 1
  }
  enz="$(row_time "${row_file}")"
  : >"${row_file}"
  run_fpm "${FIATS_MAIN}" "${example}" 0 "${row_file}" || {
    rm -f "${row_file}"
    echo "fiats/${name}: reference run failed" >&2
    return 1
  }
  ref="$(row_time "${row_file}")"
  rm -f "${row_file}"
  FIATS_ROWS["${label}"]="${label} & ${ref} & ${enz} & $(awk -v e="${enz}" -v r="${ref}" 'BEGIN { printf "%+.2f \\%%", 100 * (e - r) / r }') \\\\"
  echo "fiats/${name}: Enzyme ${enz} s, reference ${ref} s (in-code median of ${REPETITIONS} runs)"
}

# Run one benchmark, optionally appending its table row to a row file.
run_benchmark() {
  local bench="$1" row_file="${2:-}" group="${1%%/*}" name="${1#*/}"
  [ "${group}" = fiats ] && {
    run_fiats "${name}"
    return
  }
  local dir="${EXEC_ROOT}/${group}/Output" binary run_dir
  binary="${dir}/${name}.f90.tmp2"
  if [ ! -x "${binary}" ]; then
    echo "error: ${bench}: ${binary} not found (was that RUN line executed?)" >&2
    return 1
  fi
  # Benchmarks that read input files run in the directory their RUN lines prepared.
  run_dir="${dir}/${name}.f90.tmp.run"
  [ -d "${run_dir}" ] || run_dir="${PWD}"
  echo -e "${bench} (repetitions: ${REPETITIONS})\n"
  (cd "${run_dir}" && run_bench "${binary}" "${REPETITIONS}" ${row_file:+"${row_file}"})
  echo
}

# SUNDIALS table, written only if every benchmark in it produced a row.
declare -A ROW_FILES=()
write_sundials_table() {
  local output="$1" count_col="$2" label="$3" caption="$4" b
  shift 4
  for b in "$@"; do
    [ -n "${ROW_FILES[${b}]:-}" ] || {
      echo "note: not writing ${output}: ${b} was not run" >&2
      return 0
    }
  done
  {
    cat <<EOF
\\begin{table*}[t]
    \\centering
    \\begin{tabular}{c|cc|ccc}
        & \\multicolumn{2}{c|}{${count_col}} & \\multicolumn{3}{c}{Time (ms)} \\\\
        ODE & Reference & Enzyme & Reference & Enzyme & AD vs reference\\\\
        \\hline
EOF
    for b in "$@"; do cat "${ROW_FILES[${b}]}"; done
    cat <<EOF
    \\end{tabular}
    \\caption{
        ${caption}
        For the \`Reference' timings, analytical formulae are used for the Jacobians, whereas for the \`Enzyme' timings, Jacobians are computed by forward mode calls using Enzyme.
        All timings are the median of ${REPETITIONS} runs and given in milliseconds to one decimal place.
    }
    \\label{${label}}
\\end{table*}
EOF
  } >"${output}"
  echo "Wrote ${output}"
}

ROW_DIR="$(mktemp -d)"
trap 'rm -rf "${ROW_DIR}"' EXIT

# Table benchmarks run first, in table order, each writing its row to its own
# scratch file; then everything else.
RUN=0
ORDERED=("${TABLE_SUNDIALS_JF[@]}" "${TABLE_SUNDIALS_ASSEMBLED[@]}")
for b in "${BENCHMARKS[@]}"; do
  [[ " ${ORDERED[*]} " == *" ${b} "* ]] || ORDERED+=("${b}")
done
for bench in "${ORDERED[@]}"; do
  selected "${bench}" && [[ " ${BENCHMARKS[*]} " == *" ${bench} "* ]] || continue
  if [[ " ${TABLE_SUNDIALS_JF[*]} ${TABLE_SUNDIALS_ASSEMBLED[*]} " == *" ${bench} "* ]]; then
    row_file="${ROW_DIR}/${bench//\//_}.row"
    : >"${row_file}"
    run_benchmark "${bench}" "${row_file}" || continue
    if [ "$(grep -c . "${row_file}")" -eq 1 ]; then
      ROW_FILES["${bench}"]="${row_file}"
    else
      echo "error: ${bench}: expected 1 table row, got $(grep -c . "${row_file}")" >&2
    fi
  else
    run_benchmark "${bench}" || continue
  fi
  RUN=$((RUN + 1))
done

write_sundials_table "${REPO_ROOT}/paper/table_sundials_jf.tex" "Krylov iterations" "tab:bench:sundials-jf" \
  "Runtime comparison for a selection of Jacobian-free SUNDIALS examples." "${TABLE_SUNDIALS_JF[@]}"
write_sundials_table "${REPO_ROOT}/paper/table_sundials_assembled.tex" "Newton iterations" "tab:bench:sundials-assembled" \
  "Runtime comparison for Jacobian assembly in a selection of SUNDIALS examples." "${TABLE_SUNDIALS_ASSEMBLED[@]}"

if [ ${#FIATS_ROWS[@]} -gt 0 ]; then
  TABLE_FILE="${REPO_ROOT}/paper/table_fiats.tex"
  {
    cat <<'EOF'
\begin{table}[t]
    \centering
    \begin{tabular}{c|cc|c}
        Benchmark & Reference (s) & Enzyme (s) & AD vs reference \\
        \hline
EOF
    for name in "${FIATS_ORDER[@]}"; do
      label="${FIATS_INFO[${name}]#*|}"
      [ -n "${FIATS_ROWS[${label}]:-}" ] && echo "        ${FIATS_ROWS[${label}]}"
    done
    cat <<EOF
    \\end{tabular}
    \\caption{
        Runtime comparison for the Fiats benchmarks.
        The Reference timings use the hand-coded implementation of back-propagation found in the Fiats repository, while the Enzyme timings drive back-propagation with Enzyme.
        All timings are the median of ${REPETITIONS} runs and given in seconds to one decimal place.
    }
    \\label{tab:bench:fiats}
\\end{table}
EOF
  } >"${TABLE_FILE}"
  echo -e "\nFiats timing table written to ${TABLE_FILE}"
fi

if [ "${RUN}" -eq 0 ]; then
  echo "No benchmarks ran. Available benchmarks:" >&2
  printf '  %s\n' "${BENCHMARKS[@]}" >&2
  exit 1
fi
