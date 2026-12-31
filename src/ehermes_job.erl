-module(ehermes_job).

-export_type([job_spec/0, run_result/0]).

-type job_spec() :: map().
-type run_result() :: ok | {error, term()}.

-callback run(Spec) -> run_result() when Spec :: job_spec().
-callback schedule() -> [{binary(), pos_integer()}].