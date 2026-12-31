-module(ehr_json).

-export([encode/1, decode/1]).

-spec encode(term()) -> binary().
encode(Term) ->
    iolist_to_binary(json:encode(norm(Term))).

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