"""
    FieldOrderSuggestion

A layout proposed by [`suggest_field_order`](@ref) for one message.

- `message` is the fully qualified message name.
- `current_size` and `suggested_size` are the sizes in bytes before and after
  reordering. Both are `missing` when the size depends on length parameters.
- `suggested_order` lists field names in decreasing alignment order, preserving
  declaration order among fields with equal alignment.
"""
struct FieldOrderSuggestion
    message::String
    current_size::Union{Missing, Int}
    suggested_size::Union{Missing, Int}
    suggested_order::Vector{String}
end

function Base.show(io::IO, ::MIME"text/plain", suggestion::FieldOrderSuggestion)

    print(io, suggestion.message)
    if ismissing(suggestion.current_size)
        println(io, " (possible savings depend on length parameters)")
    else
        println(io, " (", suggestion.current_size, " → ", suggestion.suggested_size, " bytes)")
    end
    print(io, "Suggested order: ")
    join(io, suggestion.suggested_order, ", ")

end

# Compare the contents of the field lists even when the two suggestions
# came from separate calls to suggest_field_order.
function suggestion_fields(s::FieldOrderSuggestion)
    return (s.message, s.current_size, s.suggested_size, s.suggested_order)
end

function Base.:(==)(a::FieldOrderSuggestion, b::FieldOrderSuggestion)
    return isequal(suggestion_fields(a), suggestion_fields(b))
end

Base.hash(s::FieldOrderSuggestion, h::UInt) = hash(suggestion_fields(s), h)

# A message can shrink only by a multiple of its alignment. For symbolic sizes,
# bound the padding at each field boundary, including the end of the message.
# For example, a 4-byte aligned field ends on a multiple of 4, so at most 4
# bytes of padding can precede an 8-byte aligned field that follows it.
function may_reduce_padding(message)

    alignment = message.type.alignment
    previous = alignment
    padding = 0
    for field in message.fields
        current = field.type.alignment
        padding += max(0, current - previous)
        previous = current
    end
    padding += alignment - previous
    return padding >= alignment

end

function suggest_field_order!(suggestions, namespace)

    for message in namespace.messages

        # Alignments are powers of two. In decreasing alignment order each
        # field ends on a valid boundary for the next one, so the only padding
        # we need is at the end, to align the next message in an array.
        current_size = message.type.size

        if current_size isa Int

            payload = sum(field.size for field in message.fields)
            suggested_size = layout_expression(:round, payload, message.type.alignment)
            suggested_size == current_size && continue

        else

            may_reduce_padding(message) || continue
            current_size = suggested_size = missing

        end

        # Julia's stable sort keeps equally aligned fields in declaration order.
        fields = sort(message.fields; by = field -> field.type.alignment, rev = true)
        push!(suggestions, FieldOrderSuggestion(
            message.type.name,
            current_size,
            suggested_size,
            [field.name for field in fields],
        ))

    end

    for child in namespace.namespaces
        suggest_field_order!(suggestions, child)
    end
    return suggestions

end

"""
    suggest_field_order(specification::NamespaceSpec, name; base_dir = pwd())
    suggest_field_order(definitions::AbstractDict, name; base_dir = pwd())
    suggest_field_order(input_file::AbstractString, name)

Suggests field orders that minimize message padding without changing the definitions.
`name` is the root namespace used for generation. Inputs and includes follow
`generate_julia`. Invalid message definitions raise an `ArgumentError`.

Returns a `Vector{FieldOrderSuggestion}`, empty when there are no suggestions.
Each suggestion considers one message with its nested types left unchanged.

Concrete layouts are reported only when they shrink. For symbolic layouts both
sizes are `missing`. A suggestion means the alignment requirements alone cannot
rule out savings. Particular lengths or relationships between fields may make
the original order equally compact.
"""
function suggest_field_order(
    specification::NamespaceSpec,
    name::AbstractString;
    base_dir::AbstractString = pwd(),
)
    return suggest_field_order!(FieldOrderSuggestion[], resolve(specification, name, base_dir))
end

function suggest_field_order(
    definitions::AbstractDict,
    name::AbstractString;
    base_dir::AbstractString = pwd(),
)
    return suggest_field_order(NamespaceSpec(definitions), name; base_dir)
end

function suggest_field_order(input_file::AbstractString, name::AbstractString)
    return suggest_field_order(load_specification(input_file), name)
end
