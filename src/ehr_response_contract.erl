-module(ehr_response_contract).

%% Response-contract compliance for bare-extraction / array-only prompts
%% (AB-DIAGNOSIS-EHAB-2026-12-31-r1-r1 section 7; principal ruling D-2142).
%%
%% The agent-core turn carries the completion through engine-mediated
%% response generation under an identical logical prompt (same model pin,
%% same SYSTEM slot, user message verbatim). On prompts whose phrasing
%% class demands a bare value - "Answer with the bare X only" / "as a
%% sorted JSON array of strings" - the engine wrapped semantically-correct
%% answers in conversational prose + markdown fence / backtick wrap, and
%% the strict graders (exact_match whole-string equality; set_eq
%% bracket-anchored parse, campaign_lib.py digest 71c6efba) failed them:
%% 13 delta rows, agent-core -5 / tools -3, EHAB-2026-12-31-r1 run-001.
%% Diagnosis section 3: bracket-extracting the array from the recorded
%% content reproduces the corpus expected set on 11/11 set_eq delta rows;
%% backtick-stripping AC-05 r1 yields the expected token. Zero knowledge
%% misses - the failure is presentation, so the fix belongs here, builder
%% side; graders stay strict (diagnosis section 6.1).
%%
%% This module normalizes the final-response content at the turn boundary
%% when and only when BOTH hold:
%%   1. the prompt phrasing class fires (json_array | bare_token; semantic
%%      and other classes are never touched), AND
%%   2. the extraction is unambiguous:
%%        json_array  - exactly one fenced string-array (first closed
%%                      fence whose trimmed inner starts with '[' and
%%                      decodes to a list of binaries), else exactly one
%%                      top-level bracket-balanced array in the prose that
%%                      decodes to a list of binaries; otherwise unchanged.
%%        bare_token  - whole-content single-line fence wrap with a
%%                      lowercase language tag, or whole-content backtick
%%                      wrap with no inner backtick/newline; otherwise
%%                      unchanged (prose-wrapped bare answers are NOT
%%                      guessed at - the grader stays strict).
%% Ambiguous or unverifiable content passes through UNCHANGED: a format
%% fail extraction cannot safely repair remains a fail. Telemetry carries
%% the applied class so normalization is auditable, never silent.
%%
%% Measured on the committed run-001 bytes (test/contract_test.escript
%% response_contract_replay): the transform flips all 12 format-class
%% delta rows + the shared TL-06 r0 to pass under the strict grader
%% mirror, with zero pass->fail regressions across the focus surfaces.

-export([comply/2, classify/1]).

-type class() :: json_array | bare_token | none.
-type wire_msg() :: map().

-spec comply(binary(), [wire_msg()]) -> {binary(), class(), boolean()}.
comply(Content, UserMsgs) ->
    case classify(UserMsgs) of
        none ->
            {Content, none, false};
        Class ->
            case extract(Content, Class) of
                {ok, New} when New =/= Content -> {New, Class, true};
                _ -> {Content, Class, false}
            end
    end.

-spec classify([wire_msg()]) -> class().
classify(UserMsgs) when is_list(UserMsgs) ->
    case last_user_content(UserMsgs) of
        <<>> -> none;
        C -> classify_content(C)
    end;
classify(_) ->
    none.

%% The turn's user messages arrive wire-shaped (binary keys); the prompt
%% under test is the LAST user message of the turn (history messages are
%% prior turns and must not re-trigger classification).
last_user_content(Msgs) ->
    lists:foldl(fun(M, Acc) ->
        case role_of(M) of
            <<"user">> -> content_of(M);
            _ -> Acc
        end
    end, <<>>, Msgs).

role_of(M) when is_map(M) ->
    bin(maps:get(<<"role">>, M, maps:get(role, M, undefined)));
role_of(_) ->
    <<>>.

content_of(M) when is_map(M) ->
    bin(maps:get(<<"content">>, M, maps:get(content, M, undefined)));
content_of(_) ->
    <<>>.

%% Phrasing classes derived from the frozen corpus (corpus/items/*.json,
%% MANIFEST sha b22846ec): every array item ends "as a sorted JSON array
%% of strings"; every bare item carries "Answer with the bare X only".
%% Substring match on the lowercased prompt; conservative by design - a
%% prompt outside these phrasings is class none and never transformed.
classify_content(C) ->
    Low = to_lower(C),
    case has_sub(Low, <<"json array of strings">>)
         orelse has_sub(Low, <<"sorted json array">>) of
        true -> json_array;
        false ->
            case has_sub(Low, <<"answer with the bare">>) of
                true -> bare_token;
                false -> none
            end
    end.

has_sub(Hay, Needle) -> binary:match(Hay, Needle) =/= nomatch.

to_lower(C) -> list_to_binary(string:lowercase(binary_to_list(C))).

%% ---------------------------------------------------------------- extract

extract(Content, json_array) ->
    case fenced_string_array(Content) of
        {ok, Arr} -> {ok, Arr};
        none -> bracket_string_array(Content)
    end;
extract(Content, bare_token) ->
    strip_wrap(Content).

%% First CLOSED fence whose trimmed inner (language tag stripped) starts
%% with '[' and decodes to a list of binaries. binary:split on the fence
%% delimiter yields interiors at EVEN 1-based part indices (part 1 is the
%% text before the first delimiter); an interior is closed iff a
%% delimiter follows it (index < last part count). Measured 2027-01-01 on
%% the committed run-001 bytes: fence interiors decode via ehr_json:decode
%% including the multi-line TL-06 shape.
fenced_string_array(Content) ->
    Parts = binary:split(Content, <<"```">>, [global]),
    fenced_scan(Parts, 1, length(Parts)).

fenced_scan([Interior | Rest], I, N) ->
    case I rem 2 =:= 0 andalso I < N of
        true ->
            case fence_candidate(Interior) of
                {ok, Arr} -> {ok, Arr};
                none -> fenced_scan(Rest, I + 1, N)
            end;
        false ->
            fenced_scan(Rest, I + 1, N)
    end;
fenced_scan([], _I, _N) ->
    none.

fence_candidate(Interior) ->
    T = string:trim(strip_lang_tag(Interior)),
    case starts_with(T, <<"[">>) of
        true -> validate_string_array(T);
        false -> none
    end.

%% Strip a leading language tag line ("json\n") from a fence interior,
%% only when the tag line is short and carries no '[' (so an inline
%% array after the delimiter is never eaten).
strip_lang_tag(P) ->
    case binary:split(P, <<"\n">>) of
        [Tag, Rest] when byte_size(Tag) =< 16 ->
            case has_sub(Tag, <<"[">>) of
                false -> Rest;
                true -> P
            end;
        _ ->
            P
    end.

validate_string_array(T) ->
    case ehr_json:decode(T) of
        {ok, L} when is_list(L) ->
            case lists:all(fun(B) -> is_binary(B) end, L) of
                true -> {ok, T};
                false -> none
            end;
        _ ->
            none
    end.

%% Fallback (no usable fence): exactly one top-level bracket-balanced
%% array in the prose, quote/escape aware, decoding to a list of
%% binaries. Multiple distinct top-level arrays are ambiguous -> none
%% (conservative: the strict grader fail stands).
bracket_string_array(Content) ->
    case scan_arrays(Content, 1, 0, undefined, false, false, []) of
        {ok, [Arr]} -> validate_string_array(Arr);
        _ -> none
    end.

scan_arrays(Bin, Pos, _Depth, _Start, _InQuote, _Escape, Acc)
        when Pos > byte_size(Bin) ->
    {ok, lists:reverse(Acc)};
scan_arrays(Bin, Pos, Depth, Start, InQuote, Escape, Acc) ->
    C = binary:at(Bin, Pos - 1),
    case InQuote of
        true ->
            %% Inside a JSON string: an escaped byte is a literal and must
            %% NOT toggle quote state; only an unescaped " closes it and
            %% an unescaped backslash arms the next byte as literal.
            case {Escape, C} of
                {true, _} ->
                    scan_arrays(Bin, Pos + 1, Depth, Start, true, false, Acc);
                {false, QuoteByte} when QuoteByte =:= $" ->
                    scan_arrays(Bin, Pos + 1, Depth, Start, false, false, Acc);
                {false, BackslashByte} when BackslashByte =:= $\\ ->
                    scan_arrays(Bin, Pos + 1, Depth, Start, true, true, Acc);
                {false, _} ->
                    scan_arrays(Bin, Pos + 1, Depth, Start, true, false, Acc)
            end;
        false ->
            case C of
                $" ->
                    scan_arrays(Bin, Pos + 1, Depth, Start, true, false, Acc);
                $[ ->
                    D2 = Depth + 1,
                    S2 = case Depth of
                             0 -> Pos;
                             _ -> Start
                         end,
                    scan_arrays(Bin, Pos + 1, D2, S2, false, false, Acc);
                $] ->
                    case Depth of
                        0 ->
                            scan_arrays(Bin, Pos + 1, Depth, Start,
                                         false, false, Acc);
                        _ ->
                            D2 = Depth - 1,
                            case {D2, Start} of
                                {0, S} when S =/= undefined ->
                                    %% Pos/Start are 1-based; binary:part wants
                                    %% the 0-based offset of '['.
                                    Arr = binary:part(Bin, S - 1, Pos - S + 1),
                                    scan_arrays(Bin, Pos + 1, D2, undefined,
                                                 false, false, [Arr | Acc]);
                                _ ->
                                    scan_arrays(Bin, Pos + 1, D2, Start,
                                                 false, false, Acc)
                            end
                    end;
                _ ->
                    scan_arrays(Bin, Pos + 1, Depth, Start, false, false,
                                 Acc)
            end
    end.

%% Bare-token class: unwrap whole-content single-line wraps only.
%% Shape discipline: extract/2 must return {ok, Binary} | none for comply's
%% {ok, New} match - fence_wrap and backtick_wrap both yield {ok, Inner}.
strip_wrap(Content) ->
    T = string:trim(Content),
    case fence_wrap(T) of
        {ok, Inner} -> {ok, Inner};
        none -> backtick_wrap(T)
    end.

fence_wrap(T) ->
    case has_prefix_and_suffix(T, <<"```">>) of
        true ->
            Raw = binary:part(T, 3, byte_size(T) - 6),
            Inner = string:trim(strip_bare_lang_tag(Raw)),
            case single_line(Inner) andalso not has_sub(Inner, <<"`">>) of
                true -> {ok, Inner};
                false -> none
            end;
        false ->
            none
    end.

%% Language-tag strip restricted to pure-lowercase word tags (json/xml/
%% text) so first-line prose is never eaten; the result must stay
%% single-line (multi-line fence content is ambiguous for a bare answer).
%% A tagged fence splits into >= 2 parts (tag line + body lines incl. the
%% trailing empty line), so strip the head line only when it is a lang word.
strip_bare_lang_tag(P) ->
    case binary:split(P, <<"\n">>) of
        [Tag | RestParts] when length(RestParts) >= 1 ->
            case is_lang_word(string:lowercase(binary_to_list(Tag))) of
                true -> binary:join(RestParts, <<"\n">>);
                false -> P
            end;
        _ ->
            P
    end.

is_lang_word(L) when is_list(L) ->
    length(L) > 0 andalso length(L) =< 16 andalso
        lists:all(fun(C) -> C >= $a andalso C =< $z end, L);
is_lang_word(_) ->
    false.

backtick_wrap(T) ->
    case has_prefix_and_suffix(T, <<"`">>) andalso byte_size(T) >= 2 of
        true ->
            Inner = binary:part(T, 1, byte_size(T) - 2),
            case single_line(Inner) andalso not has_sub(Inner, <<"`">>) of
                true ->
                    It = string:trim(Inner),
                    case It of
                        <<>> -> none;
                        _ -> {ok, It}
                    end;
                false ->
                    none
            end;
        false ->
            none
    end.

%% ---------------------------------------------------------------- helpers

single_line(B) -> binary:match(B, <<"\n">>) =:= nomatch.

has_prefix_and_suffix(T, Wrap) ->
    N = byte_size(Wrap),
    byte_size(T) >= 2 * N andalso
        starts_with(T, Wrap) andalso
        ends_with(T, Wrap).

starts_with(T, Pfx) ->
    byte_size(T) >= byte_size(Pfx) andalso
        binary:part(T, 0, byte_size(Pfx)) =:= Pfx.

ends_with(T, Sfx) ->
    byte_size(T) >= byte_size(Sfx) andalso
        binary:part(T, byte_size(T) - byte_size(Sfx), byte_size(Sfx)) =:= Sfx.

bin(undefined) -> <<>>;
bin(B) when is_binary(B) -> B;
bin(L) when is_list(L) -> list_to_binary(L);
bin(A) when is_atom(A) -> atom_to_binary(A, utf8).