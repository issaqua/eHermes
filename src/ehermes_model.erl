-module(ehermes_model).

-export_type([model_id/0, chat_message/0, completion/0]).

-type model_id() :: binary().
-type chat_message() :: map().
-type completion() :: {ok, map()} | {error, term()}.

-callback chat(Model, Messages) -> completion() when
    Model :: model_id(), Messages :: [chat_message()].