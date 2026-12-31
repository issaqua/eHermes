-module(ehr_provider_http).

%% OpenAI-completions wire adapter for ehermes_model (ADR-0003 row F).
%% Raw gen_tcp HTTP/1.1 client with an incremental SSE reader: the pinned
%% OTP 29 build ignores httpc {stream, true} (measured 2026-12-31, probes
%% p1/p2) and gen_tcp:recv returns CHARLISTS on this build (measured, p3)
%% - both facts are handled here. HTTP only in v1; https fails closed.
%% Request JSON is hand-rolled deterministic encoding (OTP 29 json:encode
%% rejects binary map keys - measured 2026-12-28); responses decode via
%% ehr_json:decode (json:decode measured working, binary keys).

-export([chat/3, chat/4]).

-export_type([result/0, opts/0]).

-type result() :: {ok, map()} | {error, term()}.
-type opts() :: map().

-define(DEFAULT_TIMEOUT_MS, 60000).
-define(DEFAULT_MAX_TOKENS, 1024).
-define(ERROR_EXCERPT, 512).

-spec chat(binary(), binary(), [map()]) -> result().
chat(Url, Model, Messages) ->
    chat(Url, Model, Messages, #{}).

-spec chat(binary(), binary(), [map()], opts()) -> result().
chat(Url, Model, Messages, Opts)
        when is_binary(Url), is_binary(Model), is_list(Messages),
             is_map(Opts) ->
    Timeout = pos_int(maps:get(timeout_ms, Opts, ?DEFAULT_TIMEOUT_MS)),
    Stream = bool(maps:get(stream, Opts, true)),
    case url_parts(Url) of
        {ok, <<"http">>, Host, Port, Path} ->
            Body = encode_request(Model, Messages, Stream, Opts),
            T0 = erlang:monotonic_time(milli_seconds),
            case open(Host, Port, Timeout) of
                {ok, S} ->
                    Res = transaction(S, Host, Port, Path, Body, Stream,
                                      Opts, T0, Timeout),
                    _ = gen_tcp:close(S),
                    Res;
                {error, R} ->
                    {error, {connect_failed, R}}
            end;
        {ok, <<"https">>, _, _, _} ->
            {error, {unsupported_scheme, https}};
        {error, R} ->
            {error, {bad_endpoint, R}}
    end;
chat(_, _, _, _) ->
    {error, {bad_args, chat}}.

%% ---------------------------------------------------------------- config

pos_int(I) when is_integer(I), I > 0 -> I;
pos_int(_) -> ?DEFAULT_TIMEOUT_MS.

bool(true) -> true;
bool(false) -> false;
bool(_) -> true.

-spec url_parts(binary()) ->
    {ok, binary(), binary(), inet:port_number(), binary()} | {error, term()}.
url_parts(Url) ->
    case binary:split(Url, <<"://">>) of
        [Scheme, Rest] ->
            case binary:split(Rest, <<"/">>) of
                [HostPort, Path0] ->
                    parse_host_port(Scheme, HostPort, <<"/", Path0/binary>>);
                [HostPort] ->
                    parse_host_port(Scheme, HostPort, <<"/">>)
            end;
        _ ->
            {error, {malformed_url, Url}}
    end.

parse_host_port(Scheme, HostPort, Path) ->
    case binary:split(HostPort, <<":">>) of
        [Host, PortStr] ->
            case port_int(PortStr) of
                P when is_integer(P) -> {ok, Scheme, Host, P, Path};
                error -> {error, {bad_port, PortStr}}
            end;
        [Host] ->
            {ok, Scheme, Host, default_port(Scheme), Path}
    end.

default_port(<<"http">>) -> 80;
default_port(_) -> 443.

port_int(B) ->
    try list_to_integer(binary_to_list(B)) of
        I when I > 0, I < 65536 -> I;
        _ -> error
    catch
        error:badarg -> error
    end.

%% ---------------------------------------------------------------- wire

open(Host, Port, Timeout) ->
    gen_tcp:connect(binary_to_list(Host), Port,
                    [{active, false}, {packet, raw}], Timeout).

transaction(S, Host, Port, Path, Body, Stream, Opts, T0, Timeout) ->
    Req = request_iolist(Host, Port, Path, Body, Stream, Opts),
    case gen_tcp:send(S, Req) of
        ok ->
            read_response(S, Stream, Opts, T0, Timeout);
        {error, R} ->
            {error, {send_failed, R}}
    end.

request_iolist(Host, Port, Path, Body, Stream, Opts) ->
    Auth = case maps:get(key, Opts, undefined) of
               K when is_binary(K), byte_size(K) > 0 ->
                   ["Authorization: Bearer ", K, "\r\n"];
               _ ->
                   []
           end,
    Accept = case Stream of
                 true -> <<"Accept: text/event-stream\r\n">>;
                 false -> <<"Accept: application/json\r\n">>
             end,
    ["POST ", Path, " HTTP/1.1\r\n",
     "Host: ", Host, ":", integer_to_binary(Port), "\r\n",
     Auth,
     "Content-Type: application/json\r\n",
     Accept,
     "Content-Length: ", integer_to_binary(byte_size(Body)), "\r\n",
     "Connection: close\r\n\r\n",
     Body].

recv(S, Timeout) ->
    case gen_tcp:recv(S, 0, Timeout) of
        {ok, Data} when is_list(Data) -> {ok, list_to_binary(Data)};
        {ok, Data} when is_binary(Data) -> {ok, Data};
        {error, R} -> {error, R}
    end.

read_response(S, Stream, Opts, T0, Timeout) ->
    case read_headers(S, <<>>, Timeout) of
        {ok, Status, Headers, Rest} ->
            handle_status(S, Status, Headers, Rest, Stream, Opts, T0,
                          Timeout);
        {error, R} ->
            {error, R}
    end.

read_headers(S, Buf, Timeout) ->
    case binary:split(Buf, <<"\r\n\r\n">>) of
        [_, Rest] ->
            finish_headers(Buf, Rest);
        _ ->
            case recv(S, Timeout) of
                {ok, Data} ->
                    read_headers(S, <<Buf/binary, Data/binary>>, Timeout);
                {error, R} ->
                    {error, {header_read_failed, R}}
            end
    end.

finish_headers(Raw, Rest) ->
    case binary:split(Raw, <<"\r\n">>, [global]) of
        [StatusLine | HeaderLines] ->
            case status_code(StatusLine) of
                C when is_integer(C) ->
                    {ok, C, header_map(HeaderLines), Rest};
                error ->
                    {error, {bad_status_line, StatusLine}}
            end;
        _ ->
            {error, {bad_headers, Raw}}
    end.

status_code(Line) ->
    case binary:split(Line, <<" ">>) of
        [<<"HTTP/1.1">> | _] -> code_of(Line);
        [<<"HTTP/1.0">> | _] -> code_of(Line);
        _ -> error
    end.

code_of(Line) ->
    case binary:split(Line, <<" ">>, [global]) of
        [_Proto, C] -> int(C);
        [_Proto, C, _Rest] -> int(C);
        _ -> error
    end.

int(B) ->
    try list_to_integer(binary_to_list(B)) of
        I -> I
    catch
        error:badarg -> error
    end.

header_map(Lines) ->
    lists:foldl(fun(L, Acc) ->
        case binary:split(L, <<":">>) of
            [K, V] ->
                Acc#{lower(K) => string:trim(V)};
            _ ->
                Acc
        end
    end, #{}, Lines).

lower(B) ->
    list_to_binary(string:lowercase(binary_to_list(B))).

excerpt(B) when byte_size(B) =< ?ERROR_EXCERPT -> B;
excerpt(B) -> binary:part(B, 0, ?ERROR_EXCERPT).

%% ---------------------------------------------------------------- status

handle_status(S, 200, Headers, Rest, Stream, _Opts, T0, Timeout) ->
    CT = maps:get(<<"content-type">>, Headers, <<>>),
    Chunked = is_chunked(Headers),
    case Stream andalso is_sse(CT) of
        true ->
            stream_loop(S, <<>>, <<>>, Chunked, stream_state(), T0, Timeout);
        false ->
            case read_body(S, Rest, Headers, Timeout) of
                {ok, Full} ->
                    finish_buffered(Full, T0);
                {error, R} ->
                    {error, R}
            end
    end;
handle_status(S, Status, Headers, Rest, _Stream, _Opts, _T0, Timeout) ->
    case read_body(S, Rest, Headers, Timeout) of
        {ok, Full} ->
            {error, {http_status, Status, excerpt(Full)}};
        {error, R} ->
            {error, {http_status, Status, {body_read_failed, R}}}
    end.

is_sse(CT) ->
    binary:match(CT, <<"text/event-stream">>) =/= nomatch.

is_chunked(Headers) ->
    TE = maps:get(<<"transfer-encoding">>, Headers, <<>>),
    binary:match(TE, <<"chunked">>) =/= nomatch.

%% ---------------------------------------------------------------- bodies

read_body(S, Rest, Headers, Timeout) ->
    case maps:get(<<"content-length">>, Headers, undefined) of
        undefined ->
            drain(S, Rest, Timeout);
        LenStr ->
            case int(LenStr) of
                N when is_integer(N), N >= 0 ->
                    read_exact(S, Rest, N, Timeout);
                _ ->
                    drain(S, Rest, Timeout)
            end
    end.

read_exact(_S, Acc, N, _Timeout) when byte_size(Acc) >= N ->
    {ok, binary:part(Acc, 0, N)};
read_exact(S, Acc, N, Timeout) ->
    case recv(S, Timeout) of
        {ok, Data} ->
            read_exact(S, <<Acc/binary, Data/binary>>, N, Timeout);
        {error, R} ->
            case Acc of
                <<>> -> {error, {body_read_failed, R}};
                _ -> {ok, Acc}
            end
    end.

drain(S, Acc, Timeout) ->
    case recv(S, Timeout) of
        {ok, Data} ->
            drain(S, <<Acc/binary, Data/binary>>, Timeout);
        {error, closed} ->
            {ok, Acc};
        {error, timeout} ->
            {ok, Acc};
        {error, R} ->
            case Acc of
                <<>> -> {error, {body_read_failed, R}};
                _ -> {ok, Acc}
            end
    end.

%% ---------------------------------------------------------------- buffered

finish_buffered(Full, T0) ->
    WallMs = erlang:monotonic_time(milli_seconds) - T0,
    case ehr_json:decode(Full) of
        {ok, J} when is_map(J) ->
            case choices_head(J) of
                {ok, Choice} ->
                    Content = message_content(Choice),
                    ToolCalls = message_tool_calls(Choice),
                    {ok, base_result(Content, WallMs, WallMs, false, J,
                                     ToolCalls)};
                error ->
                    {error, {no_choices, excerpt(Full)}}
            end;
        {ok, Other} ->
            {error, {bad_json_shape, Other}};
        {error, R} ->
            {error, {json_decode_failed, R}}
    end.

message_content(Choice) ->
    Msg = maps:get(<<"message">>, Choice, #{}),
    case maps:get(<<"content">>, Msg, undefined) of
        C when is_binary(C) -> C;
        _ -> <<>>
    end.

message_tool_calls(Choice) ->
    Msg = maps:get(<<"message">>, Choice, #{}),
    case maps:get(<<"tool_calls">>, Msg, []) of
        TCs when is_list(TCs) ->
            [normalize_tc(T) || T <- TCs, is_map(T)];
        _ ->
            []
    end.

normalize_tc(T) ->
    Fun0 = maps:get(<<"function">>, T, #{}),
    {Name, Args} = case Fun0 of
                       F when is_map(F) ->
                           {maps:get(<<"name">>, F, <<>>),
                            maps:get(<<"arguments">>, F, <<>>)};
                       _ ->
                           {<<>>, <<>>}
                   end,
    #{<<"id">> => maps:get(<<"id">>, T, null),
      <<"name">> => bin(Name),
      <<"arguments">> => bin(Args)}.

base_result(Content, TtftMs, WallMs, Streamed, J, ToolCalls) ->
    Usage = case maps:get(<<"usage">>, J, undefined) of
                U when is_map(U) -> U;
                _ -> #{}
            end,
    Finish = case maps:get(<<"finish_reason">>, hd_choices(J), undefined) of
                 F when is_binary(F) -> F;
                 _ -> undefined
             end,
    #{content => Content, ttft_ms => TtftMs, wall_ms => WallMs,
      streamed => Streamed, finish_reason => Finish, usage => Usage,
      tool_calls => ToolCalls}.

hd_choices(J) ->
    case maps:get(<<"choices">>, J, []) of
        [C | _] when is_map(C) -> C;
        _ -> #{}
    end.

%% ---------------------------------------------------------------- streaming

stream_state() ->
    #{content => <<>>, ttft => undefined, usage => undefined,
      finish => undefined, done => false, tool_calls => #{}}.

%% Chunk-framing buffer and SSE buffer are threaded SEPARATELY (measured
%% 2026-12-31, campaign prep): mixing chunk framing bytes into the SSE buffer
%% and feeding the normalized SSE remainder back to next_chunk desynced the
%% size-line parser -> intermittent {bad_chunk_framing} (CR-13 r2).
stream_loop(S, FramingBuf, SseBuf, ChunkMode, St, T0, Timeout) ->
    case maps:get(done, St) of
        true ->
            finish_stream(St, T0);
        false ->
            case ChunkMode of
                true ->
                    case next_chunk(S, FramingBuf, Timeout) of
                        {ok, Data, FramingBuf2, finished} ->
                            consume(<<SseBuf/binary, Data/binary>>, S, true,
                                    FramingBuf2, true, St, T0, Timeout);
                        {ok, Data, FramingBuf2, continue} ->
                            consume(<<SseBuf/binary, Data/binary>>, S, true,
                                    FramingBuf2, false, St, T0, Timeout);
                        {error, R} ->
                            {error, {stream_failed, R}}
                    end;
                false ->
                    case recv(S, Timeout) of
                        {ok, Data} ->
                            consume(<<SseBuf/binary, Data/binary>>, S, false,
                                    <<>>, false, St, T0, Timeout);
                        {error, closed} ->
                            consume(SseBuf, S, false, <<>>, true, St, T0, Timeout);
                        {error, R} ->
                            {error, {stream_failed, R}}
                    end
            end
    end.

%% Consume buffered bytes as SSE events; loop until done, closed, or
%% more bytes are needed.
consume(Buf, S, ChunkMode, FramingBuf, Closed, St, T0, Timeout) ->
    Norm = binary:replace(Buf, <<"\r\n">>, <<"\n">>, [global]),
    case split_events(Norm) of
        {events, Evs, Rest} ->
            St2 = apply_events(Evs, St),
            case maps:get(done, St2) of
                true ->
                    finish_stream(St2, T0);
                false when Closed ->
                    finish_stream(St2, T0);
                false ->
                    case ChunkMode of
                        true ->
                            stream_loop(S, FramingBuf, Rest, true, St2, T0, Timeout);
                        false ->
                            stream_loop(S, <<>>, Rest, false, St2, T0, Timeout)
                    end
            end;
        {incomplete, _} ->
            case Closed of
                true ->
                    finish_stream(St, T0);
                false ->
                    stream_loop(S, FramingBuf, Buf, ChunkMode, St, T0, Timeout)
            end
    end.

split_events(Norm) ->
    Parts = binary:split(Norm, <<"\n\n">>, [global]),
    case Parts of
        [_] ->
            {incomplete, Norm};
        _ ->
            {events, lists:sublist(Parts, length(Parts) - 1),
             lists:last(Parts)}
    end.

apply_events([], St) -> St;
apply_events([Ev | Rest], St) ->
    apply_events(Rest, apply_event(Ev, St)).

apply_event(Ev, St) ->
    Lines = binary:split(Ev, <<"\n">>, [global]),
    lists:foldl(fun apply_line/2, St, Lines).

apply_line(Line, St) ->
    case data_payload(Line) of
        {ok, <<"[DONE]">>} ->
            St#{done := true};
        {ok, Payload} ->
            case ehr_json:decode(Payload) of
                {ok, J} when is_map(J) ->
                    ingest_event(J, St);
                _ ->
                    St
            end;
        error ->
            St
    end.

data_payload(Line) ->
    case binary:split(Line, <<"data:">>) of
        [_, Rest] -> {ok, trim_leading_space(Rest)};
        _ -> error
    end.

trim_leading_space(<<" ", R/binary>>) -> R;
trim_leading_space(B) -> B.

ingest_event(J, St) ->
    St1 = case J of
              #{<<"usage">> := U} when is_map(U) -> St#{usage := U};
              _ -> St
          end,
    case choices_head(J) of
        {ok, Choice} ->
            ingest_choice(Choice, St1);
        error ->
            St1
    end.

ingest_choice(Choice, St) ->
    #{content := C0, ttft := Ttf0} = St,
    Delta = maps:get(<<"delta">>, Choice,
                     maps:get(<<"message">>, Choice, #{})),
    St1 = case maps:get(<<"content">>, Delta, undefined) of
              C when is_binary(C), byte_size(C) > 0 ->
                  T = case Ttf0 of
                          undefined -> erlang:monotonic_time(milli_seconds);
                          V -> V
                      end,
                  St#{content => <<C0/binary, C/binary>>, ttft := T};
              _ ->
                  St
          end,
    St2 = case maps:get(<<"finish_reason">>, Choice, undefined) of
              FR when is_binary(FR) -> St1#{finish := FR};
              _ -> St1
          end,
    case maps:get(<<"tool_calls">>, Delta, undefined) of
        TCs when is_list(TCs) ->
            St2#{tool_calls := merge_tool_calls(maps:get(tool_calls, St2, #{}),
                                                TCs)};
        _ ->
            St2
    end.

merge_tool_calls(Acc, Deltas) ->
    lists:foldl(fun(D, A) -> merge_one_tc(D, A) end, Acc, Deltas).

merge_one_tc(D, Acc) when is_map(D) ->
    Id = maps:get(<<"index">>, D, maps:get(<<"id">>, D, 0)),
    IdKey = index_key(Id),
    Prev = maps:get(IdKey, Acc, #{}),
    Acc#{IdKey => merge_tc(Prev, D)};
merge_one_tc(_, Acc) ->
    Acc.

index_key(I) when is_integer(I) -> I;
index_key(B) when is_binary(B) ->
    case int(B) of
        I when is_integer(I) -> I;
        _ -> 0
    end;
index_key(_) ->
    0.

merge_tc(Prev, D) ->
    Fun0 = maps:get(<<"function">>, D, #{}),
    {Name, ArgsFrag} = case Fun0 of
                           F when is_map(F) ->
                               {maps:get(<<"name">>, F, undefined),
                                maps:get(<<"arguments">>, F, <<>>)};
                           _ ->
                               {undefined, <<>>}
                       end,
    Id = case maps:get(<<"id">>, D, undefined) of
             undefined -> maps:get(<<"id">>, Prev, undefined);
             V -> V
         end,
    Out0 = case Prev of
               P when is_map(P) -> P;
               _ -> #{}
           end,
    Out1 = case Name of
               undefined -> Out0;
               N -> Out0#{<<"name">> => N}
           end,
    Frag = case maps:get(<<"arguments">>, Out1, <<>>) of
               A when is_binary(A) -> A;
               _ -> <<>>
           end,
    FragS = case ArgsFrag of
                B when is_binary(B) -> B;
                _ -> <<>>
            end,
    Out2 = Out1#{<<"arguments">> => <<Frag/binary, FragS/binary>>},
    case Id of
        undefined -> Out2;
        V2 -> Out2#{<<"id">> => V2}
    end.

choices_head(J) ->
    case maps:get(<<"choices">>, J, []) of
        [C | _] when is_map(C) -> {ok, C};
        _ -> error
    end.

%% Chunked transfer-encoding reader. {ok, Data, RestBuf, finished|continue}.
next_chunk(S, Buf, Timeout) ->
    case chunk_size_line(Buf) of
        {ok, 0, Rest} ->
            {ok, <<>>, Rest, finished};
        {ok, N, Rest} when N > 0 ->
            case byte_size(Rest) >= N + 2 of
                true ->
                    Data = binary:part(Rest, 0, N),
                    Tail = binary:part(Rest, N + 2, byte_size(Rest) - N - 2),
                    {ok, Data, Tail, continue};
                false ->
                    case recv(S, Timeout) of
                        {ok, D} ->
                            next_chunk(S, <<Rest/binary, D/binary>>, Timeout);
                        {error, R} ->
                            {error, R}
                    end
            end;
        incomplete ->
            case recv(S, Timeout) of
                {ok, D} ->
                    next_chunk(S, <<Buf/binary, D/binary>>, Timeout);
                {error, R} ->
                    {error, R}
            end;
        error ->
            {error, {bad_chunk_framing}}
    end.

chunk_size_line(Buf) ->
    case binary:split(Buf, <<"\r\n">>) of
        [Line, Rest] ->
            case hex_size(Line) of
                N when is_integer(N), N >= 0 -> {ok, N, Rest};
                _ -> error
            end;
        _ ->
            incomplete
    end.

hex_size(B) ->
    try list_to_integer(binary_to_list(B), 16) of
        N -> N
    catch
        error:badarg -> -1
    end.

finish_stream(St, T0) ->
    WallMs = erlang:monotonic_time(milli_seconds) - T0,
    #{content := Content, ttft := Ttf, usage := Usage,
      finish := Finish, tool_calls := TCs} = St,
    TtftMs = case Ttf of
                 undefined -> WallMs;
                 V -> V - T0
             end,
    {ok, #{content => Content, ttft_ms => TtftMs, wall_ms => WallMs,
           streamed => true, finish_reason => Finish,
           usage => case Usage of
                        U when is_map(U) -> U;
                        _ -> #{}
                    end,
           tool_calls => tool_calls_list(TCs)}}.

tool_calls_list(TCs) when map_size(TCs) =:= 0 -> [];
tool_calls_list(TCs) ->
    Sorted = lists:sort(maps:to_list(TCs)),
    [begin
         #{<<"name">> := N} = V,
         #{<<"id">> => maps:get(<<"id">>, V, null),
           <<"name">> => N,
           <<"arguments">> => maps:get(<<"arguments">>, V, <<>>)}
     end || {_, V} <- Sorted, maps:is_key(<<"name">>, V)].

%% ---------------------------------------------------------------- request

encode_request(Model, Messages, Stream, Opts) ->
    MaxTokens = pos_int(maps:get(max_tokens, Opts, ?DEFAULT_MAX_TOKENS)),
    Base = #{<<"model">> => Model,
             <<"messages">> => norm_wire_messages(Messages),
             <<"stream">> => Stream,
             <<"max_tokens">> => MaxTokens},
    Body = case Stream of
               true ->
                   Base#{<<"stream_options">> =>
                             #{<<"include_usage">> => true}};
               false ->
                   Base
           end,
    ehr_json:encode_canonical(Body).

norm_wire_messages(Msgs) ->
    [norm_wire_msg(M) || M <- Msgs, is_map(M)].

norm_wire_msg(M) ->
    Role = bin(maps:get(<<"role">>, M, maps:get(role, M, undefined))),
    Content = case maps:get(<<"content">>, M, undefined) of
                  undefined ->
                      case maps:get(content, M, undefined) of
                          undefined -> <<>>;
                          V -> bin(V)
                      end;
                  V ->
                      bin(V)
              end,
    Base = #{<<"role">> => Role, <<"content">> => Content},
    AddTc = case maps:get(<<"tool_calls">>, M, undefined) of
                undefined ->
                    Base;
                TCs when is_list(TCs) ->
                    Base#{<<"tool_calls">> => TCs}
            end,
    case maps:get(<<"tool_call_id">>, M, undefined) of
        undefined -> AddTc;
        V2 -> AddTc#{<<"tool_call_id">> => bin(V2)}
    end.

bin(undefined) -> <<>>;
bin(B) when is_binary(B) -> B;
bin(L) when is_list(L) -> list_to_binary(L);
bin(A) when is_atom(A) -> atom_to_binary(A, utf8);
bin(I) when is_integer(I) -> integer_to_binary(I).