#!/bin/bash
# Run the Enzyme Fortran benchmarks directly from their lit Output directories.
#
# Usage: bench.sh [options] [benchmark ...]
#
# Options:
#   -r, --repetitions N   repetition count passed to each benchmark (default: 9)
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

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${SCRIPT_DIR}"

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

usage() {
  sed -n '2,23p' "${BASH_SOURCE[0]}"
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

run_benchmark() {
  # Runs one benchmark, optionally passing a table-row scratch file as the
  # second argument so the program appends its table row to it.
  local bench="$1" row_file="${2:-}"
  local group name output_dir binary run_dir
  group="${bench%%/*}"
  name="${bench#*/}"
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
for bench in "${BENCHMARKS[@]}"; do
  if ! matches_filter "${bench}"; then
    continue
  fi
  run_benchmark "${bench}" || continue
  RUN=$((RUN + 1))
done

if [ "${RUN}" -eq 0 ]; then
  echo "No benchmarks matched. Available benchmarks:" >&2
  for bench in "${BENCHMARKS[@]}"; do
    echo "  ${bench}" >&2
  done
  exit 1
fi
