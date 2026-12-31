-module(ehr_kanban).
-behaviour(gen_server).

-include("ehermes.hrl").

-export([start_link/0, init/1, handle_call/3, handle_cast/2,
         handle_info/2, terminate/2, code_change/3,
         create_board/1, list_boards/0, create_card/2, list_cards/1,
         claim_card/2, move_card/2, run_prompt/2]).

-spec start_link() -> {ok, pid()} | ignore | {error, term()}.
start_link() ->
    gen_server:start_link({local, ehr_kanban}, ?MODULE, [], []).

-spec init(list()) -> {ok, map()}.
init([]) ->
    {ok, #{}}.

-spec create_board(binary()) -> {ok, binary()} | {error, term()}.
create_board(Name) when is_binary(Name) ->
    Id = ehermes_store:new_id(),
    Now = os:system_time(milli_seconds),
    B = #kanban_board{id = Id, slug = Name, name = Name, status = open,
                      epoch = 1, created_ms = Now, updated_ms = Now},
    case ehermes_store:write(kanban_boards, Id, B) of
        {ok, _} -> {ok, Id};
        {error, R} -> {error, R}
    end;
create_board(_) ->
    {error, bad_name}.

-spec list_boards() -> [#kanban_board{}].
list_boards() ->
    [B || {_K, B} <- ehermes_store:scan(kanban_boards),
          element(1, B) =:= kanban_board].

-spec create_card(binary(), binary()) -> {ok, binary()} | {error, term()}.
create_card(BoardId, Title) when is_binary(BoardId), is_binary(Title) ->
    Id = ehermes_store:new_id(),
    Now = os:system_time(milli_seconds),
    C = #kanban_card{id = Id, board_id = BoardId, title = Title,
                     body = <<>>, assignee = undefined, status = todo,
                     priority = 0, parents = [], created_by = node(),
                     epoch = 1, version = 1, created_ms = Now,
                     started_ms = undefined, completed_ms = undefined},
    case ehermes_store:write(kanban_cards, Id, C) of
        {ok, _} -> {ok, Id};
        {error, R} -> {error, R}
    end;
create_card(_, _) ->
    {error, bad_card}.

-spec list_cards(binary()) -> [#kanban_card{}].
list_cards(BoardId) ->
    [C || {_K, C} <- ehermes_store:scan(kanban_cards),
          element(1, C) =:= kanban_card,
          C#kanban_card.board_id =:= BoardId].

-spec claim_card(binary(), term()) -> ok | {error, term()}.
claim_card(CardId, Claimant) ->
    case ehermes_store:claim(<<"kanban">>, <<"card">>, CardId, Claimant) of
        ok ->
            case ehermes_store:read(kanban_cards, CardId) of
                {ok, C} when element(1, C) =:= kanban_card ->
                    _ = ehermes_store:write(kanban_cards, CardId,
                                            C#kanban_card{assignee = Claimant}),
                    ok;
                _ ->
                    ok
            end;
        {error, R} ->
            {error, R}
    end.

-spec move_card(binary(), atom()) -> ok | {error, term()}.
move_card(CardId, Status) when is_atom(Status) ->
    case ehermes_store:read(kanban_cards, CardId) of
        {ok, C} when element(1, C) =:= kanban_card ->
            C1 = C#kanban_card{status = Status,
                               version = C#kanban_card.version + 1},
            case ehermes_store:write(kanban_cards, CardId, C1) of
                {ok, _} -> ok;
                {error, R} -> {error, R}
            end;
        {error, R} ->
            {error, R};
        _ ->
            {error, not_found}
    end;
move_card(_, _) ->
    {error, bad_status}.

%% Kanban surface hook: a card's title+body is the prompt; the card is
%% claimed (claims table, fail-closed), moved running -> done/error around
%% one gateway-ingest turn. Opts pass through to ehr_gateway:ingest
%% (profile, model, session_id, channel, meta, timeout_ms) plus claimant.
-spec run_prompt(binary(), map()) -> {ok, map()} | {error, term()}.
run_prompt(CardId, Opts) when is_binary(CardId), is_map(Opts) ->
    case ehermes_store:read(kanban_cards, CardId) of
        {ok, C} when element(1, C) =:= kanban_card ->
            Claimant = maps:get(claimant, Opts, {kanban, node()}),
            case claim_card(CardId, Claimant) of
                ok ->
                    Prompt = <<(C#kanban_card.title)/binary, "\n",
                               (C#kanban_card.body)/binary>>,
                    _ = move_card(CardId, running),
                    Profile = maps:get(profile, Opts, <<"default">>),
                    Envelope0 = maps:without([claimant, profile], Opts),
                    Envelope = Envelope0#{prompt => Prompt},
                    R = ehr_gateway:ingest(Profile, Envelope),
                    _ = move_card(CardId,
                                  case R of
                                      {ok, _} -> done;
                                      _ -> error
                                  end),
                    R;
                {error, R} ->
                    {error, R}
            end;
        {error, not_found} ->
            {error, not_found};
        _ ->
            {error, {bad_card_row}}
    end;
run_prompt(_, _) ->
    {error, bad_args}.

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