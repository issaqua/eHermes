-module(ehr_store_ids).
-behaviour(gen_server).

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3, new_id/0]).

-define(SERVER, ?MODULE).
-define(COUNTER_MAX, 4095).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ?SERVER}, ?MODULE, [], []).

-spec new_id() -> binary().
new_id() ->
    gen_server:call(?SERVER, new_id).

-spec init(list()) -> {ok, term()}.
init([]) ->
    {ok, fresh_state()}.

-spec fresh_state() -> {integer(), pos_integer(), non_neg_integer()}.
fresh_state() ->
    {os:system_time(milli_seconds), rand:uniform(?COUNTER_MAX),
     random_base()}.

-spec random_base() -> non_neg_integer().
random_base() ->
    <<Base:62, _:2>> = crypto:strong_rand_bytes(8),
    Base.

-spec next_ms_counter(pos_integer(), pos_integer()) ->
    {pos_integer(), pos_integer()}.
next_ms_counter(LastMs, Counter) ->
    Now = os:system_time(milli_seconds),
    case Now > LastMs of
        true ->
            {Now, rand:uniform(?COUNTER_MAX)};
        false when Counter < ?COUNTER_MAX ->
            {LastMs, Counter + 1};
        false ->
            timer:sleep(1),
            next_ms_counter(LastMs, Counter)
    end.

-spec handle_call(term(), term(), term()) -> {reply, term(), term()}.
handle_call(new_id, _From, {LastMs, Counter, Base}) ->
    {Ms, Ctr} = next_ms_counter(LastMs, Counter),
    Id = <<Ms:48, 7:4, Ctr:12, 2:2, Base:62>>,
    {reply, Id, {Ms, Ctr, Base}};
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_call}, State}.

-spec handle_cast(term(), term()) -> {noreply, term()}.
handle_cast(_Msg, State) ->
    {noreply, State}.

-spec handle_info(term(), term()) -> {noreply, term()}.
handle_info(_Info, State) ->
    {noreply, State}.

-spec terminate(term(), term()) -> ok.
terminate(_Reason, _State) ->
    ok.

-spec code_change(term(), term(), term()) -> {ok, term()}.
code_change(_Vsn, State, _Extra) ->
    {ok, State}.