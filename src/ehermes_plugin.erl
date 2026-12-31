-module(ehermes_plugin).

-export_type([plugin_ref/0, register_result/0]).

-type plugin_ref() :: module() | {module(), binary()}.
-type register_result() :: ok | {error, term()}.

-callback register(Ref) -> register_result() when Ref :: plugin_ref().