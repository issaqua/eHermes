-module(ehermes_tool).

-export_type([tool_schema/0, tool_result/0]).

-type tool_schema() :: map().
-type tool_result() :: {ok, term()} | {error, term()}.

-callback schema() -> tool_schema().
-callback execute(Args, Ctx) -> tool_result() when Args :: term(), Ctx :: map().
-callback check() -> ok | {error, term()}.