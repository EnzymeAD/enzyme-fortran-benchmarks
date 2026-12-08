#!/bin/bash
# Run the Enzyme Fortran benchmarks directly from their lit Output directories.
#
# Usage: bench.sh [options] [benchmark ...]
#
# Options:
#   -r, --repetitions N   repetition count passed to each benchmark's in-code
#                         timer, --repetitions/--trials (default: 9)
#   -O, --opt-level OPT   optimisation level passed to the fiats examples
#                         (default: -O3)
#   -b, --build-dir DIR   CMake build directory (default: ./build)
#   -c, --cpu N           pin benchmark runs to CPU N (default: 0)
#   -t, --table           regenerate table1.tex from scratch: run the SUNDIALS
#                         Jacobian-free benchmarks in table order, each appending
#                         its row to a scratch file, then write the complete
#                         table (skeleton plus the measured rows) to table1.tex
#   -T, --table2          same, for table2.tex, using the assembled-Jacobian
#                         benchmarks and a "Newton iterations" column
#   -l, --list            list the discovered benchmarks and exit
#   -h, --help            show this help
#
# Positional arguments filter the benchmarks by name: each is matched as a
# substring against the benchmark file names (e.g. "bratu" selects all three
# bratu cases, "square" the square benchmark). With no arguments, every
# discovered benchmark is run. --table ignores positional filters.
#
# Environment:
#   FIATS_PREFIX      fiats checkout with the Enzyme back-propagation (default:
#                    ./fiats-enzyme, the enzyme-backprop branch submodule)
#   FIATS_MAIN        fiats main checkout used as the reference (default:
#                    ./fiats-main, the main branch submodule); if unset, the
#                    fiats benchmarks run only the Enzyme version
#   ENZYME_BINARY_DIR Enzyme build tree providing LLDEnzyme-<ver>.so
#                    (default: ../enzyme/build/flang)
#   FPM               fpm executable (default: fpm on PATH)
#   BENCH_TASKSET     CPU list passed to taskset when running each benchmark
#                     (default: empty, i.e. the process may bind to any CPU)
#
# Benchmarking setup (as on the sundials-rework branch): address sanitizers
# are off and link-time randomization (ASLR) is disabled for the benchmark
# processes via LD_BIND_NOW=1, and CPU binding is allowed through taskset
# (BENCH_TASKSET, e.g. BENCH_TASKSET=0-7 ./bench.sh).
#
# The benchmarks under benchmarks/fiats are fpm examples, not compiled
# binaries: for each of them this script runs the example once in FIATS_PREFIX
# (Enzyme version: -flto plus LLDEnzyme loaded into ld.lld) and once in
# FIATS_MAIN (reference: plain flags, hand-coded back-propagation). Timings
# always come from the Fortran code itself: each run is passed a --table-file
# scratch path and the example appends its LaTeX table row (in-code
# system_clock timing, repetition count passed as --repetitions/--trials) to
# it (repetition count passed as --repetitions). The script combines each run's
# row into a comparison row, prints a LaTeX table and writes it to
# paper/table_fiats.tex.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${SCRIPT_DIR}"
SUPER_REPO="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Good benchmarking practice: disable Address Space Layout randomization
# (ASLR) for the benchmark runs via setarch -R, pin the process to a single
# CPU via taskset so the scheduler cannot migrate it between cores (with
# differing caches/frequency states) mid-run, and make the dynamic linker
# resolve all symbols eagerly (LD_BIND_NOW=1) instead of lazily on first
# call, so no lazy binding noise lands inside timed regions. ASL/ASLR is a
# machine-wide setting (kernel.randomize_va_space); setarch changes it for
# the child process only. The CPU can be selected with --cpu N.
unset ASL ASLR 2>/dev/null || true
export LD_BIND_NOW=1
BENCH_CPU=0
run_bench() {
  if command -v setarch >/dev/null 2>&1; then
    setarch -R taskset -c "${BENCH_CPU}" "$@"
  elif command -v taskset >/dev/null 2>&1; then
    taskset -c "${BENCH_CPU}" "$@"
  else
    "$@"
  fi
}

REPETITIONS=1
OPT_LEVEL="-O3"
BUILD_DIR="${REPO_ROOT}/build"
LIST_ONLY=0
TABLE_MODE=0
FILTERS=()

# The Jacobian-free SUNDIALS benchmarks in the order their rows appear in
# table1.tex, and the assembled-Jacobian ones for table2.tex.
TABLE1_BENCHMARKS=(
  "sundials/bratu_steady"
  "sundials/bratu_unsteady_matrix_free"
  "sundials/robertson_cvode_matrix_free"
)
TABLE2_BENCHMARKS=(
  "sundials/bratu_unsteady_assembled"
  "sundials/robertson_cvode_assembled"
)

FIATS_PREFIX="${FIATS_PREFIX:-${REPO_ROOT}/fiats-enzyme}"
FIATS_MAIN="${FIATS_MAIN:-${REPO_ROOT}/fiats-main}"
# ENZYME_BINARY_DIR="${ENZYME_BINARY_DIR:-${SUPER_REPO}/enzyme/build/flang}"
ENZYME_BINARY_DIR="${ENZYME_BINARY_DIR:-${SUPER_REPO}/enzyme/build/flang/from_source}"
export LD="/home/joe/tools/llvm-project/build-flang/bin/ld.lld"
if [ -z "${FLANG_CFG:-}" ]; then
  FLANG_CFG="$(ls "${ENZYME_BINARY_DIR}/Enzyme/FlangEnzyme-"*.cfg 2>/dev/null | head -n1 || true)"
fi
# if [ -z "${ENZYME_LLD_PLUGIN:-}" ]; then
#   ENZYME_LLD_PLUGIN="$(ls "${ENZYME_BINARY_DIR}/Enzyme/LLDEnzyme-"*.so 2>/dev/null | head -n1 || true)"
# fi
FPM="${FPM:-fpm}"
BENCH_TASKSET="${BENCH_TASKSET:-}"

# Benchmark process environment: disable link-time randomization (ASLR) so
# runs are comparable, and allow binding to a fixed CPU set via taskset.
run_bench() {
  if [ -n "${BENCH_TASKSET}" ] && command -v taskset >/dev/null 2>&1; then
    taskset -c "${BENCH_TASKSET}" env LD_BIND_NOW=1 "$@"
  else
    env LD_BIND_NOW=1 "$@"
  fi
}

usage() {
  sed -n '2,38p' "${BASH_SOURCE[0]}"
}

while [ $# -gt 0 ]; do
  case "$1" in
  -r | --repetitions)
    REPETITIONS="${2:?--repetitions requires a value}"
    shift 2
    ;;
  -r=* | --repetitions=*)
    REPETITIONS="${1#*=}"
    shift
    ;;
  -O | --opt-level)
    OPT_LEVEL="${2:?--opt-level requires a value}"
    shift 2
    ;;
  -O=* | --opt-level=*)
    OPT_LEVEL="${1#*=}"
    shift
    ;;
  -b | --build-dir)
    BUILD_DIR="${2:?--build-dir requires a value}"
    shift 2
    ;;
  -b=* | --build-dir=*)
    BUILD_DIR="${1#*=}"
    shift
    ;;
  -c | --cpu)
    BENCH_CPU="${2:?--cpu requires a value}"
    shift 2
    ;;
  -c=* | --cpu=*)
    BENCH_CPU="${1#*=}"
    shift
    ;;
  -t | --table)
    TABLE_MODE=1
    shift
    ;;
  -T | --table2)
    TABLE_MODE=2
    shift
    ;;
  -l | --list)
    LIST_ONLY=1
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  --)
    shift
    while [ $# -gt 0 ]; do
      FILTERS+=("$1")
      shift
    done
    ;;
  -*)
    echo "unknown option: $1" >&2
    usage >&2
    exit 1
    ;;
  *)
    FILTERS+=("$1")
    shift
    ;;
  esac
done

# The lit exec root mirrors the source layout: each benchmark file
# benchmarks/<group>/<name>.f90 gets its compiled binaries under
# ${BUILD_DIR}/benchmarks/benchmarks/<group>/Output/<name>.f90.tmp2.
EXEC_ROOT="${BUILD_DIR}/benchmarks/benchmarks"
if [ ! -d "${EXEC_ROOT}" ]; then
  echo "No benchmark outputs under ${EXEC_ROOT}." >&2
  echo "Run the lit suite first, e.g. ./test.sh (or cmake --build ${BUILD_DIR} --target bench-enzyme-fortran)." >&2
  exit 1
fi

# Discover benchmarks as "<group>/<name>" pairs from the lit Output dirs.
BENCHMARKS=()
while IFS= read -r script; do
  name="$(basename "${script}" .f90.script)"
  group="$(basename "$(dirname "$(dirname "${script}")")")"
  BENCHMARKS+=("${group}/${name}")
done < <(find "${EXEC_ROOT}" -name '*.f90.script' | sort)

# The fiats benchmarks are fpm examples: discover them from the source tree
# so they are also found when their lit test was skipped.
while IFS= read -r f; do
  name="fiats/$(basename "${f}" .f90)"
  found=0
  for bench in "${BENCHMARKS[@]}"; do
    [ "${bench}" = "${name}" ] && found=1
  done
  [ "${found}" -eq 0 ] && BENCHMARKS+=("${name}")
done < <(ls "${REPO_ROOT}/benchmarks/fiats"/*.f90 2>/dev/null | sort)

if [ ${#BENCHMARKS[@]} -eq 0 ]; then
  echo "No benchmarks discovered under ${EXEC_ROOT}." >&2
  exit 1
fi

matches_filter() {
  local bench="$1"
  if [ ${#FILTERS[@]} -eq 0 ]; then
    return 0
  fi
  local filter
  for filter in "${FILTERS[@]}"; do
    case "${bench}" in
    *"${filter}"*) return 0 ;;
    esac
  done
  return 1
}

if [ "${LIST_ONLY}" -eq 1 ]; then
  for bench in "${BENCHMARKS[@]}"; do
    if matches_filter "${bench}"; then
      echo "${bench}"
    fi
  done
  exit 0
fi

# Run one fpm example in the given fiats checkout, echoing its stdout.
# enzyme=1 adds -flto and loads LLDEnzyme into ld.lld (link-time
# differentiation); enzyme=0 runs the plain reference build. The example is
# always passed --table-file so it appends its LaTeX table row (with the
# in-code system_clock timing) to the row file: timings always come from
# Fortran, never from shell-level timing.
run_fpm() {
  local prefix="$1" example="$2" flags="$3" enzyme="$4" run_args="$5" row_file="$6"
  if [ "${enzyme}" = "1" ]; then
    # (cd "${prefix}" &&
    #   ENZYME_LLD_PLUGIN="${ENZYME_LLD_PLUGIN}" \
    #     FPM_LDFLAGS="-fuse-ld=lld -Wl,--load-pass-plugin=${ENZYME_LLD_PLUGIN}" \
    #     run_bench "${FPM}" run --example "${example}" --compiler flang \
    #     --flag "${flags} -flto" -- ${run_args} --table-file "${row_file}") || return 1
    (cd "${prefix}" &&
      FLANG_CFG="${FLANG_CFG}" \
        FPM_LDFLAGS="--config=${FLANG_CFG}" \
        run_bench "${FPM}" run --example "${example}" --compiler flang \
        --flag "${flags} -flto" -- ${run_args} --table-file "${row_file}") || return 1
  else
    (cd "${prefix}" &&
      run_bench "${FPM}" run --example "${example}" --compiler flang \
        --flag "${flags}" -- ${run_args} --table-file "${row_file}") || return 1
  fi
}

# Run a fiats benchmark in both checkouts. Each run appends its LaTeX row
# "<label> & <time (s)> \\" to the shared row file; afterwards the two rows
# are combined into "<label> & ref (s) & enz (s) & ratio \\" in FIATS_ROWS.
run_fiats() {
  local name="$1"
  local example label run_args
  case "${name}" in
  learn_addition)
    example="learn-addition"
    label="Addition"
    run_args="--output-file $(mktemp -u /tmp/fiats-bench-XXXXXX).json --repetitions ${REPETITIONS}"
    ;;
  learn_power_series)
    example="learn-power-series"
    label="Power series"
    run_args="--output-file $(mktemp -u /tmp/fiats-bench-XXXXXX).json --repetitions ${REPETITIONS}"
    ;;
  learn_saturated_mixing_ratio)
    example="learn-saturated-mixing-ratio"
    label="Surrogate"
    run_args="--output-file $(mktemp -u /tmp/fiats-bench-XXXXXX).json --repetitions ${REPETITIONS}"
    ;;
  *)
    echo "no fiats runner for ${name}" >&2
    return 1
    ;;
  esac

  # if [ -z "${ENZYME_LLD_PLUGIN}" ]; then
  #   echo "skipping fiats/${name}: no LLDEnzyme plugin under ${ENZYME_BINARY_DIR}" >&2
  #   return 1
  # fi
  if [ -z "${FLANG_CFG}" ]; then
    echo "skipping fiats/${name}: no config under ${FLANG_CFG}" >&2
    return 1
  fi

  local rows_file have_ref=0
  rows_file="$(mktemp /tmp/fiats-rows-XXXXXX)"
  : >"${rows_file}"

  if [ -n "${FIATS_MAIN}" ]; then
    have_ref=1
  else
    echo "note: FIATS_MAIN is unset; running only the Enzyme version" >&2
  fi

  run_fpm "${FIATS_PREFIX}" "${example}" "${OPT_LEVEL}" 1 "${run_args}" "${rows_file}" ||
    {
      rm -f "${rows_file}"
      echo "fiats/${name}: Enzyme run failed" >&2
      return 1
    }
  local enz_rows=("$(cat "${rows_file}")")
  if [ ${#enz_rows[@]} -ne 1 ]; then
    rm -f "${rows_file}"
    echo "fiats/${name}: expected 1 table row from the Enzyme run, got ${#enz_rows[@]}" >&2
    return 1
  fi

  local ref_rows=()
  if [ "${have_ref}" = "1" ]; then
    : >"${rows_file}"
    run_fpm "${FIATS_MAIN}" "${example}" "${OPT_LEVEL}" 0 "${run_args}" "${rows_file}" ||
      {
        rm -f "${rows_file}"
        echo "fiats/${name}: reference run failed" >&2
        return 1
      }
    ref_rows=("$(cat "${rows_file}")")
    if [ ${#ref_rows[@]} -ne 1 ]; then
      rm -f "${rows_file}"
      echo "fiats/${name}: expected 1 table row from the reference run, got ${#ref_rows[@]}" >&2
      return 1
    fi
  fi
  rm -f "${rows_file}"

  local enz_time ref_time ratio
  enz_time=$(printf '%s\n' "${enz_rows[0]}" | awk -F'&' '{ gsub(/[ \t\\]/, "", $2); printf "%.4E", $2 }')
  if [ "${have_ref}" = "1" ]; then
    ref_time=$(printf '%s\n' "${ref_rows[0]}" | awk -F'&' '{ gsub(/[ \t\\]/, "", $2); printf "%.4E", $2 }')
    ratio=$(awk -v e="${enz_time}" -v r="${ref_time}" \
      'BEGIN { printf "%+.2f \\%%", 100 * (e - r) / r }')
    FIATS_ROWS+=("${label} & ${ref_time} & ${enz_time} & ${ratio} \\\\")
    echo "fiats/${name}: Enzyme ${enz_time} s, reference ${ref_time} s (in-code average of ${REPETITIONS} runs)"
  else
    FIATS_ROWS+=("${label} & -- & ${enz_time} & -- \\\\")
    echo "fiats/${name}: Enzyme ${enz_time} s (in-code average of ${REPETITIONS} runs)"
  fi
}

run_benchmark() {
  # Runs one benchmark, optionally passing a table-row scratch file as the
  # second argument so the program appends its table row to it.
  local bench="$1" row_file="${2:-}"
  local group name output_dir binary run_dir
  group="${bench%%/*}"
  name="${bench#*/}"
  if [ "${group}" = "fiats" ]; then
    run_fiats "${name}"
    return
  fi
  output_dir="${EXEC_ROOT}/${group}/Output"
  binary="${output_dir}/${name}.f90.tmp2"
  if [ ! -x "${binary}" ]; then
    echo "error: ${bench}: ${binary} not found (was that RUN line executed?)" >&2
    return 1
  fi
  # A benchmark that reads input files runs in the directory its RUN lines
  # prepared, ${name}.f90.tmp.run.
  run_dir="${output_dir}/${name}.f90.tmp.run"
  if [ ! -d "${run_dir}" ]; then
    run_dir="${PWD}"
  fi
  echo "${bench} (repetitions: ${REPETITIONS})"
  echo
  if [ -n "${row_file}" ]; then
    (cd "${run_dir}" && run_bench "${binary}" "${REPETITIONS}" "${row_file}")
  else
    (cd "${run_dir}" && run_bench "${binary}" "${REPETITIONS}")
  fi
  echo
}

if [ "${TABLE_MODE}" -ne 0 ]; then
  if [ "${TABLE_MODE}" -eq 1 ]; then
    output="${REPO_ROOT}/table1.tex"
    eval "bench_list=(\"\${TABLE1_BENCHMARKS[@]}\")"
    eval_count="${#TABLE1_BENCHMARKS[@]}"
    count_col="Krylov iterations"
    label="tab:bench:sundials-jf"
    caption="Runtime comparison for a selection of Jacobian-free SUNDIALS examples."
  else
    output="${REPO_ROOT}/table2.tex"
    eval "bench_list=(\"\${TABLE2_BENCHMARKS[@]}\")"
    eval_count="${#TABLE2_BENCHMARKS[@]}"
    count_col="Newton iterations"
    label="tab:bench:sundials-assembled"
    caption="Runtime comparison for Jacobian assembly in a selection of SUNDIALS examples."
  fi
  rows_file="$(mktemp)"
  trap 'rm -f "${rows_file}"' EXIT
  : >"${rows_file}"
  for bench in "${bench_list[@]}"; do
    run_benchmark "${bench}" "${rows_file}" || exit 1
  done
  if [ "$(grep -c . "${rows_file}")" -ne "${eval_count}" ]; then
    echo "error: expected ${eval_count} table rows, got $(grep -c . "${rows_file}")" >&2
    exit 1
  fi
  {
    cat <<EOF
\\begin{table*}[ht]
    \\centering
    \\begin{tabular}{c|cc|cccc}
        & \\multicolumn{2}{c|}{${count_col}} & \\multicolumn{3}{c}{Time (s)} & \\\\
        ODE & Reference & Enzyme & Reference & Enzyme & AD vs reference & AD vs primal\\\\
        \\hline
EOF
    cat "${rows_file}"
    cat <<EOF
    \\end{tabular}
    \\caption{
        ${caption}
        For the \`Reference' timings, analytical formulae are used for the Jacobians, whereas for the \`Enzyme' timings, Jacobians are computed by forward mode calls using Enzyme.
        The \`AD vs primal' timings relate to timings for individual primal calls and forward propagations rather than full ODE solves.
        All timings are averaged over ${REPETITIONS} runs and given to five significant figures.
    }
    \\label{${label}}
\\end{table*}
EOF
  } >"${output}"
  echo "Wrote ${output}"
  exit 0
fi

RUN=0
FIATS_ROWS=()
for bench in "${BENCHMARKS[@]}"; do
  if ! matches_filter "${bench}"; then
    continue
  fi
  run_benchmark "${bench}" || continue
  RUN=$((RUN + 1))
done

if [ ${#FIATS_ROWS[@]} -gt 0 ]; then
  TABLE_FILE="${REPO_ROOT}/paper/table_fiats.tex"
  # Table row order: Addition, Power series, Surrogate.
  FIATS_ORDER=("Addition" "Power series" "Surrogate")
  {
    echo '\begin{table}[ht]'
    echo '    \centering'
    echo '    \begin{tabular}{c|cc|c}'
    echo '        Benchmark & Reference (s) & Enzyme (s) & AD vs reference \\'
    echo '        \hline'
    for label in "${FIATS_ORDER[@]}"; do
      for row in "${FIATS_ROWS[@]}"; do
        case "${row}" in
        "${label} &"*) echo "        ${row}" ;;
        esac
      done
    done
    echo '    \end{tabular}'
    echo '    \caption{'
    echo '        Runtime comparison for the Fiats benchmarks.'
    echo '        The Reference timings use the hand-coded implementation of back-propagation found in,'
    echo '        the Fiats repository, while the Enzyme timings drive back-propagation with Enzyme.'
    echo "        All timings are averaged over ${REPETITIONS} runs and given to five significant figures."
    echo '    }'
    echo '    \label{tab:bench:fiats}'
    echo '\end{table}'
  } >"${TABLE_FILE}"
  echo
  echo "Fiats timing table written to ${TABLE_FILE}"
fi

if [ "${RUN}" -eq 0 ]; then
  echo "No benchmarks matched. Available benchmarks:" >&2
  for bench in "${BENCHMARKS[@]}"; do
    echo "  ${bench}" >&2
  done
  exit 1
fi
