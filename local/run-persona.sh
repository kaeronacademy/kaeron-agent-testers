#!/usr/bin/env bash
# Called by run-local.ps1 for one persona (its settings are in the environment).
# A file rather than `bash -c '...'`: Windows PowerShell 5.1 mangles quotes it passes to programs.
set -o pipefail
# PowerShell deletes a variable set to '', and run_agent.sh uses `set -u`: give the empty ones back
for v in BLOCK_HOSTS COLOR_FILTER NETWORK REPLAY_TRACES REPAIR LLM_BASE_URL LLM_API_KEY APP_REF APP_COMMIT; do
  export "$v=${!v-}"
done
bash scripts/android/run_agent.sh 2>&1 | tee "$(cygpath -u "$RUN_LOG")"
