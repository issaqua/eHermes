-module(ehermes_channel).

-export_type([channel_handle/0, inbound/0, send_result/0]).

-type channel_handle() :: term().
-type inbound() :: {ok, term()} | {error, term()}.
-type send_result() :: ok | {error, term()}.

-callback connect(Handle) -> {ok, channel_handle()} | {error, term()} when
    Handle :: term().
-callback handle_in(Message, State) -> {ok, term(), term()} | {error, term()} when
    Message :: term(), State :: term().
-callback send(Handle, Message) -> send_result() when
    Handle :: channel_handle(), Message :: term().