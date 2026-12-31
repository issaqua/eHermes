-module(ehr_hex).

-export([encode/1, decode/1]).

-define(NIBBLES, <<"0123456789abcdef">>).

-spec encode(binary()) -> binary().
encode(Bin) ->
    encode_bytes(binary_to_list(Bin), []).

-spec encode_bytes(list(), list()) -> binary().
encode_bytes([], Acc) ->
    list_to_binary(lists:reverse(Acc));
encode_bytes([N | Rest], Acc) when is_integer(N), N >= 0, N =< 255 ->
    encode_bytes(Rest, [nibble(N div 16), nibble(N band 15) | Acc]).

-spec nibble(non_neg_integer()) -> binary().
nibble(N) ->
    binary:part(?NIBBLES, N, 1).

-spec decode(binary()) -> binary().
decode(Hex) when byte_size(Hex) rem 2 =:= 0 ->
    decode_pairs(Hex, []);
decode(_) ->
    erlang:error({badarg, hex_odd_length}).

-spec decode_pairs(binary(), list()) -> binary().
decode_pairs(<<>>, Acc) ->
    list_to_binary(lists:reverse(Acc));
decode_pairs(<<A:8, B:8, Rest/binary>>, Acc) ->
   decode_pairs(Rest, [<<((nibble_val(A) bsl 4) + nibble_val(B)):8>> | Acc]).

-spec nibble_val(byte()) -> non_neg_integer().
nibble_val(C) when C >= $0, C =< $9 -> C - $0;
nibble_val(C) when C >= $a, C =< $f -> C - $a + 10;
nibble_val(C) when C >= $A, C =< $F -> C - $A + 10;
nibble_val(C) -> erlang:error({badarg, {bad_nibble, C}}).