-module(ehr_skills).
-behaviour(gen_server).

-include("ehermes.hrl").

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         record_usage/2, list_usage/0]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_skills}, ?MODULE, [], []).

-spec init(list()) -> {ok, map()}.
init([]) ->
    {ok, #{}}.

-spec record_usage(binary(), atom()) -> {ok, binary()} | {error, term()}.
record_usage(Skill, Outcome) when is_binary(Skill), is_atom(Outcome) ->
    Id = ehermes_store:new_id(),
    Row = #skill_usage{id = Id, skill = Skill,
                       invoked_ms = os:system_time(milli_seconds),
                       outcome = Outcome, epoch = 1},
    case ehermes_store:write(skill_usage, Id, Row) of
        {ok, _} -> {ok, Id};
        {error, R} -> {error, R}
    end;
record_usage(_, _) ->
    {error, bad_usage}.

-spec list_usage() -> [#skill_usage{}].
list_usage() ->
    [U || {_K, U} <- ehermes_store:scan(skill_usage),
          element(1, U) =:= skill_usage].

-spec handle_call(term(), term(), map()) -> {reply, term(), map()}.
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_call}, State}.

-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast(_Msg, State) ->
    {noreply, State}.

-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info(_Info, State) ->
    {noreply, State}.

-spec terminate(term(), map()) -> ok.
terminate(_Reason, _State) ->
    ok.

-spec code_change(term(), map(), term()) -> {ok, map()}.
code_change(_Vsn, State, _Extra) ->
    {ok, State}.