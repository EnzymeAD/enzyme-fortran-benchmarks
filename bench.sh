#!/bin/bash
# Run the Enzyme Fortran benchmarks directly from their lit Output directories.
#
# Usage: bench.sh [options] [benchmark ...]
#
# Options:
#   -r, --repetitions N   repetition count passed to each benchmark (default: 9)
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
#   FIATS_MODEL_JSON  E3SM surrogate model.json for concurrent-inferences
#                     (default: build/dependencies/model.json if present)
#   ENZYME_BINARY_DIR Enzyme build tree providing LLDEnzyme-<ver>.so
#                    (default: ../enzyme/build/flang)
#   FPM               fpm executable (default: fpm on PATH)
#
# The benchmarks under benchmarks/fiats are fpm examples, not compiled
# binaries: for each of them this script runs the example in FIATS_PREFIX
# (Enzyme version: -flto plus LLDEnzyme loaded into ld.lld) and in FIATS_MAIN
# (reference: plain flags, hand-coded back-propagation), times both, and
# prints a LaTeX table in the style of table1.tex/table2.tex and writes it to
# table_fiats.tex in this directory.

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

REPETITIONS=9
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
# Default to the model.json downloaded at configure time, if present.
FIATS_MODEL_JSON="${FIATS_MODEL_JSON:-${REPO_ROOT}/build/dependencies/model.json}"
if [ ! -f "${FIATS_MODEL_JSON}" ]; then
  FIATS_MODEL_JSON=""
fi
ENZYME_BINARY_DIR="${ENZYME_BINARY_DIR:-${SUPER_REPO}/enzyme/build/flang}"
if [ -z "${ENZYME_LLD_PLUGIN:-}" ]; then
  ENZYME_LLD_PLUGIN="$(ls "${ENZYME_BINARY_DIR}/Enzyme/LLDEnzyme-"*.so 2>/dev/null | head -n1 || true)"
fi
FPM="${FPM:-fpm}"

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
# so they are also found when their lit test was skipped (e.g.
# concurrent-inferences without FIATS_MODEL_JSON at configure time).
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

# Run one fpm example in the given fiats checkout and echo the wall time in
# seconds. enzyme=1 adds -flto and loads LLDEnzyme into ld.lld (link-time
# differentiation); enzyme=0 runs the plain reference build.
time_fpm() {
  local prefix="$1" example="$2" flags="$3" enzyme="$4" run_args="$5"
  local start end
  start=$(date +%s%N)
  if [ "${enzyme}" = "1" ]; then
    (cd "${prefix}" &&
      ENZYME_LLD_PLUGIN="${ENZYME_LLD_PLUGIN}" \
        FPM_LDFLAGS="-fuse-ld=lld -Wl,--load-pass-plugin=${ENZYME_LLD_PLUGIN}" \
        "${FPM}" run --example "${example}" --compiler flang \
        --flag "${flags} -flto" -- ${run_args} >/dev/null) || return 1
  else
    (cd "${prefix}" &&
      "${FPM}" run --example "${example}" --compiler flang \
        --flag "${flags}" -- ${run_args} >/dev/null) || return 1
  fi
  end=$(date +%s%N)
  awk -v s="${start}" -v e="${end}" 'BEGIN { printf "%.6f", (e - s) / 1e9 }'
}

# Run a fiats benchmark in both checkouts, REPETITIONS times each, and append a
# LaTeX table row "label & ref (s) & enz (s) & ratio \" to FIATS_ROWS.
run_fiats() {
  local name="$1"
  local example label run_args
  case "${name}" in
  learn_addition)
    example="learn-addition"
    label="Addition"
    run_args="--output-file $(mktemp -u /tmp/fiats-bench-XXXXXX).json"
    ;;
  learn_power_series)
    example="learn-power-series"
    label="Power series"
    run_args="--output-file $(mktemp -u /tmp/fiats-bench-XXXXXX).json"
    ;;
  concurrent_inferences)
    example="concurrent-inferences"
    label="Surrogate"
    if [ -z "${FIATS_MODEL_JSON}" ]; then
      echo "skipping fiats/${name}: FIATS_MODEL_JSON is not set (row kept as placeholder)" >&2
      FIATS_ROWS+=("${label} & -- & -- & -- \\\\")
      return 0
    fi
    run_args="--network ${FIATS_MODEL_JSON} --trials ${REPETITIONS} --do-concurrent"
    ;;
  *)
    echo "no fiats runner for ${name}" >&2
    return 1
    ;;
  esac

  if [ -z "${ENZYME_LLD_PLUGIN}" ]; then
    echo "skipping fiats/${name}: no LLDEnzyme plugin under ${ENZYME_BINARY_DIR}" >&2
    return 1
  fi

  local r t enz_sum=0 ref_sum=0 have_ref=0
  if [ -n "${FIATS_MAIN}" ]; then
    have_ref=1
  else
    echo "note: FIATS_MAIN is unset; running only the Enzyme version" >&2
  fi
  for r in $(seq 1 "${REPETITIONS}"); do
    t=$(time_fpm "${FIATS_PREFIX}" "${example}" "${OPT_LEVEL}" 1 "${run_args}") ||
      {
        echo "fiats/${name}: Enzyme run failed" >&2
        return 1
      }
    enz_sum=$(awk -v a="${enz_sum}" -v b="${t}" 'BEGIN { printf "%.6f", a + b }')
    if [ "${have_ref}" = "1" ]; then
      t=$(time_fpm "${FIATS_MAIN}" "${example}" "${OPT_LEVEL}" 0 "${run_args}") ||
        {
          echo "fiats/${name}: reference run failed" >&2
          return 1
        }
      ref_sum=$(awk -v a="${ref_sum}" -v b="${t}" 'BEGIN { printf "%.6f", a + b }')
    fi
  done

  local enz_avg ref_avg ratio
  enz_avg=$(awk -v s="${enz_sum}" -v n="${REPETITIONS}" 'BEGIN { printf "%.4f", s / n }')
  if [ "${have_ref}" = "1" ]; then
    ref_avg=$(awk -v s="${ref_sum}" -v n="${REPETITIONS}" 'BEGIN { printf "%.4f", s / n }')
    ratio=$(awk -v e="${enz_avg}" -v r="${ref_avg}" \
      'BEGIN { printf "%+.2f \\%%", 100 * (e - r) / r }')
    FIATS_ROWS+=("${label} & ${ref_avg} & ${enz_avg} & ${ratio} \\\\")
  else
    FIATS_ROWS+=("${label} & -- & ${enz_avg} & -- \\\\")
  fi
  if [ "${have_ref}" = "1" ]; then
    echo "fiats/${name}: Enzyme ${enz_avg} s, reference ${ref_avg} s (average of ${REPETITIONS})"
  else
    echo "fiats/${name}: Enzyme ${enz_avg} s (average of ${REPETITIONS})"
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
  TABLE_FILE="${REPO_ROOT}/table_fiats.tex"
  # Table row order: Addition, Power series, Surrogate.
  FIATS_ORDER=("Addition" "Power series" "Surrogate")
  {
    echo '\begin{table*}[ht]'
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
    echo "        All timings are averaged over ${REPETITIONS} runs."
    echo '    }'
    echo '    \label{tab:bench:fiats}'
    echo '\end{table*}'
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
