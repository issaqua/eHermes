%% CHG-2026-1216-01 Q1 fold (spec t_fa98aff8 §4 R1/R2; kanban t_851fee46):
%% receipt-timeout classification boundary + lease-headroom retry gate.
%% Upstream anchors: storage_errors.py is_receipt_timeout (pinned guard C8a-i)
%% and turn_facade_lease.py retry gate (C1/C2, identical shape to the
%% pre-existing lock-contention gate). Exact marker bytes, case-insensitive
%% substring over the lowercased text; the prompt-seam exit-shape binding
%% keeps model/provider timeouts out of the retry branch (fail closed, C6).
%% No exception-class hierarchy exists in the Erlang tree — classify on
%% marker bytes and seam shape only (spec §3 upstream drift note).
-module(ehr_receipt_timeout).

-export([is_receipt_timeout/1,
         is_prompt_receipt_timeout_exit/2,
         retry_allowed/4,
         slice_ms/0,
         margin_ms/0]).

-define(RECEIPT_TIMEOUT_MARKER, <<"worker_receipt_timeout">>).
%% Defaults mirror upstream x1000: refresh_interval 60.0 s,
%% _REFRESH_EXPIRY_MARGIN_S 2.0 s (spec §4 constants table).
-define(DEFAULT_SLICE_MS, 60000).
-define(DEFAULT_MARGIN_MS, 2000).

%% R1: true iff the lowercased binary form of the error text contains the
%% exact marker bytes. Narrow by design: generic timeouts ("read timeout
%% after 20s"), lock text, floor refusals, unknown_call never qualify.
-spec is_receipt_timeout(term()) -> boolean().
is_receipt_timeout(Term) ->
    Low = list_to_binary(string:lowercase(binary_to_list(to_text(Term)))),
    binary:match(Low, ?RECEIPT_TIMEOUT_MARKER) =/= nomatch.

%% R1 seam binding: only a prompt-seam gen_server:call exit that proves the
%% request was SENT and went UNANSWERED qualifies (ehr_gateway:do_ingest is
%% the single chokepoint; other seams surface errors as values, never as
%% these shapes). Two measured shapes on OTP 29 (q_probe_deadcall /
%% q_probe_neverreply, 2027-01-01):
%%   {timeout,{gen_server,call,[Pid,{prompt,..},T]}}  -- reply window expired
%%   {normal,{gen_server,call,[Pid,{prompt,..},T]}}   -- callee received the
%%       call and exited without replying (0 ms); same unanswered-receipt
%%       class upstream's marker catches — retryable within headroom, NOT
%%       a dead session (liveness proof lives in the noproc-shape clause).
-spec is_prompt_receipt_timeout_exit(term(), pid()) -> boolean().
is_prompt_receipt_timeout_exit({timeout, {gen_server, call, [Pid, {prompt, _, _}, _]}},
                               Pid) ->
    true;
is_prompt_receipt_timeout_exit({normal, {gen_server, call, [Pid, {prompt, _, _}, _]}},
                               Pid) ->
    true;
is_prompt_receipt_timeout_exit(_, _) ->
    false.

%% R2 headroom gate (pure arithmetic, upstream shape preserved):
%% retry iff E + S + M < B; terminal authority exhaustion iff >= B.
%% Two clocks stay distinct: the caller passes elapsed-since-first-attempt
%% (E), the slice (S), the margin (M) and the budget (B) — no collapsing.
-spec retry_allowed(non_neg_integer(), non_neg_integer(),
                     non_neg_integer(), non_neg_integer()) -> boolean().
retry_allowed(ElapsedMs, SliceMs, MarginMs, BudgetMs) ->
    ElapsedMs + SliceMs + MarginMs < BudgetMs.

-spec slice_ms() -> non_neg_integer().
slice_ms() ->
    env_int(ehr_receipt_slice_ms, ?DEFAULT_SLICE_MS).

-spec margin_ms() -> non_neg_integer().
margin_ms() ->
    env_int(ehr_receipt_margin_ms, ?DEFAULT_MARGIN_MS).

env_int(Key, Default) ->
    case application:get_env(ehermes, Key) of
        {ok, N} when is_integer(N), N >= 0 -> N;
        _ -> Default
    end.

to_text(B) when is_binary(B) -> B;
to_text(A) when is_atom(A) -> atom_to_binary(A, utf8);
to_text(L) when is_list(L) -> iolist_to_binary(L);
to_text(T) -> iolist_to_binary(io_lib:format("~tp", [T])).