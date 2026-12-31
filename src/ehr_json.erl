-module(ehr_json).

-export([encode/1, encode_canonical/1, decode/1]).

-spec encode(term()) -> binary().
encode(Term) ->
    iolist_to_binary(json:encode(norm(Term))).

%% Deterministic canonical JSON (sorted keys, no insignificant whitespace):
%% OTP 29 json:encode rejects binary map keys (measured 2026-12-28), so the
%% wire/request and tool-result encoders are hand-rolled here. Accepts maps
%% with binary/atom/integer keys; values binary | integer | float | atom
%% (true/false/null/undefined) | list | map. Anything else is a badarg error.
-spec encode_canonical(term()) -> binary().
encode_canonical(V) ->
    iolist_to_binary(jcanon_i(V)).

jcanon_i(true) -> <<"true">>;
jcanon_i(false) -> <<"false">>;
jcanon_i(null) -> <<"null">>;
jcanon_i(undefined) -> <<"null">>;
jcanon_i(B) when is_binary(B) -> jstring(B);
jcanon_i(I) when is_integer(I) -> integer_to_binary(I);
jcanon_i(F) when is_float(F) -> float_to_binary(F, [short]);
jcanon_i(A) when is_atom(A) -> jstring(atom_to_binary(A, utf8));
jcanon_i(L) when is_list(L) ->
    ["[", jjoin([jcanon_i(X) || X <- L]), "]"];
jcanon_i(M) when is_map(M) ->
    Pairs = [{kbin(K), V} || {K, V} <- maps:to_list(M)],
    Sorted = lists:sort(Pairs),
    ["{",
     jjoin([[jstring(K), ":", jcanon_i(V)] || {K, V} <- Sorted]),
     "}"];
jcanon_i(Other) ->
    erlang:error({json_unrepresentable, Other}).

kbin(K) when is_binary(K) -> K;
kbin(K) when is_atom(K) -> atom_to_binary(K, utf8);
kbin(K) when is_integer(K) -> integer_to_binary(K);
kbin(_) -> erlang:error({json_bad_key}).

jstring(B) ->
    ["\"", jesc(B, []), "\""].

jesc(<<>>, Acc) -> lists:reverse(Acc);
jesc(<<34, Rest/binary>>, Acc) -> jesc(Rest, ["\\\"" | Acc]);
jesc(<<92, Rest/binary>>, Acc) -> jesc(Rest, ["\\\\" | Acc]);
jesc(<<C, Rest/binary>>, Acc) when C < 32 ->
    %% single accumulator element: the final lists:reverse/1 reverses the
    %% OUTER list only - consing the three pieces separately scrambled them
    %% (measured 2026-12-31: \n encoded as a0\u00 -> invalid JSON -> engine 400)
    jesc(Rest, [[<<"\\u00">>, hexd(C bsr 4), hexd(C band 15)] | Acc]);
jesc(<<C, Rest/binary>>, Acc) -> jesc(Rest, [<<C>> | Acc]).

hexd(N) when N < 10 -> $0 + N;
hexd(N) -> $a + N - 10.

jjoin([]) -> [];
jjoin([X]) -> X;
jjoin([X | R]) -> [X, "," | jjoin(R)].

-spec norm(term()) -> term().
norm(M) when is_map(M) ->
    maps:fold(fun(K, V, Acc) -> Acc#{norm_key(K) => norm(V)} end, #{}, M);
norm(L) when is_list(L) ->
    [norm(X) || X <- L];
norm(B) when is_binary(B) ->
    B;
norm(I) when is_integer(I) ->
    I;
norm(F) when is_float(F) ->
    F;
norm(A) when is_atom(A) ->
    atom_to_binary(A, utf8);
norm(Other) ->
    erlang:error({json_unrepresentable, Other}).

-spec norm_key(term()) -> binary().
norm_key(K) when is_binary(K) ->
    K;
norm_key(A) when is_atom(A) ->
    atom_to_binary(A, utf8);
norm_key(I) when is_integer(I) ->
    integer_to_binary(I);
norm_key(Other) ->
    erlang:error({json_bad_key, Other}).

-spec decode(binary() | string()) -> {ok, term()} | {error, term()}.
decode(Bin) ->
    try {ok, json:decode(Bin)} of
        R -> R
    catch
        E:C -> {error, {E, C}}
    end.