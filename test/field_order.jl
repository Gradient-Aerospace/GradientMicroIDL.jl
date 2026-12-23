module FieldOrderTests

using Test
using GradientMicroIDL
using OrderedCollections: OrderedDict
import YAML

@testset "Field order suggestions" begin

    # The two flags can share the final eight bytes. Keep their relative order
    # and leave the user's specification intact for subsequent generation.
    fields = [
        FieldSpec("first_flag", "uint8"),
        FieldSpec("timestamp", "uint64"),
        FieldSpec("second_flag", "uint8"),
    ]
    packet = MessageSpec("Packet"; fields)
    specification = NamespaceSpec(; messages = [packet])
    suggestion = only(suggest_field_order(specification, "Messages"))
    @test suggestion.message == "Messages.Packet"
    @test suggestion.suggested_order == ["timestamp", "first_flag", "second_flag"]
    @test [field.name for field in packet.fields] == ["first_flag", "timestamp", "second_flag"]

    # Check the byte counts against Julia's layout of both generated types.
    compact = MessageSpec("Compact"; fields = fields[[2, 1, 3]])
    example = NamespaceSpec(; messages = [packet, compact])
    @test only(suggest_field_order(example, "Messages")) == suggestion
    mktempdir() do directory

        path = generate_julia(example, directory, "Messages")
        root = Base.include(Module(), path)
        Base.invokelatest() do
            @test sizeof(root.Packet) == suggestion.current_size
            @test sizeof(root.Compact) == suggestion.suggested_size
            @test fieldnames(root.Compact) == Tuple(Symbol.(suggestion.suggested_order))
        end

    end

    # Moving just one flag past the timestamp trades internal padding for
    # tail padding. Neither the concrete nor the symbolic layout can shrink.
    pair = MessageSpec("Pair"; fields = fields[1:2])
    @test isempty(suggest_field_order(NamespaceSpec(; messages = [pair]), "Messages"))
    control = joinpath(@__DIR__, "..", "examples", "control.yaml")
    result = suggest_field_order(control, "Control")
    @test result isa Vector{FieldOrderSuggestion}
    @test isempty(result)

end

@testset "Length-dependent padding and includes" begin

    mktempdir() do directory

        # The same message saves eight bytes for N = 7 and none for N = 8.
        # A concrete use of the template lets us check exact savings again.
        write(joinpath(directory, "packets.yaml"), """
            messages:
              Packet:
                parameters:
                  N: int64
                fields:
                  values: uint8[N]
                  timestamp: uint64
                  enabled: uint8
              Compact:
                parameters:
                  N: int64
                fields:
                  timestamp: uint64
                  values: uint8[N]
                  enabled: uint8
              Envelope:
                fields:
                  tag: uint8
                  packet: Packet{7}
                  flag: uint8
            """)
        path = joinpath(directory, "messages.yaml")
        write(path, "namespaces:\n  Sensors: packets.yaml\n")
        suggestions = suggest_field_order(path, "Messages")
        @test suggestions isa Vector{FieldOrderSuggestion}
        @test length(suggestions) == 2
        packet, envelope = suggestions
        @test packet.message == "Messages.Sensors.Packet"
        @test ismissing(packet.current_size) && ismissing(packet.suggested_size)
        @test packet.suggested_order == ["timestamp", "values", "enabled"]
        @test envelope.message == "Messages.Sensors.Envelope"
        @test envelope.current_size == 40
        @test envelope.suggested_size == 32

        # The plain-text display used by @warn should show every field name,
        # even when the logger would abbreviate a vector on its own.
        @test repr("text/plain", packet) ==
            "Messages.Sensors.Packet (possible savings depend on length parameters)\n" *
            "Suggested order: timestamp, values, enabled"
        @test repr("text/plain", envelope) ==
            "Messages.Sensors.Envelope (40 → 32 bytes)\nSuggested order: packet, tag, flag"

        # Dictionary and native inputs resolve relative includes the same way.
        definitions = YAML.load_file(path; dicttype = OrderedDict{Any, Any})
        for input in (definitions, NamespaceSpec(definitions))
            result = suggest_field_order(input, "Messages"; base_dir = directory)
            @test isequal(result, suggestions)
            @test hash(result) == hash(suggestions)
        end

        source = generate_julia(path, directory, "Messages")
        root = Base.include(Module(), source)
        Base.invokelatest() do
            @test sizeof(root.Sensors.Packet{7}) > sizeof(root.Sensors.Compact{7})
            @test sizeof(root.Sensors.Packet{8}) == sizeof(root.Sensors.Compact{8})
        end

    end

end

end # module FieldOrderTests
