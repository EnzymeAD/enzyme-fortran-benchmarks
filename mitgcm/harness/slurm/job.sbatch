#!/bin/bash -l
#SBATCH --nodes=1
#SBATCH --exclusive
#
# One harness step on an exclusive compute node. Submitted by harness/submit.py:
#   sbatch job.sbatch build.py EXPERIMENT VARIANT ...
#   sbatch job.sbatch run.py EXPERIMENT VARIANT --steps N ...

set -eo pipefail
. "$BENCH_REPO_DIR/toolchain/env.sh"

echo "node $(hostname), job $SLURM_JOB_ID, $(date)"
echo "command: $*"
script=$1
shift
python3 "$BENCH_REPO_DIR/harness/$script" "$@"
