require "yaml"

module Aforo
  # The Aforo contract 1.1.0 shipped with the app (copied from the pinned spec into
  # config/contract; a spec fails if the copies drift): OpenAPI, problem catalog and seed.
  module Contract
    DIR = Rails.root.join("config", "contract")

    module_function

    def read(name) = File.read(DIR.join(name), encoding: "UTF-8")

    # YAML → JSON-compatible values: timestamps the YAML loader types as Time/Date stay strings.
    def load_yaml(text) = plain(YAML.safe_load(text, permitted_classes: [ Date, Time ], aliases: true))

    def plain(v)
      case v
      when Hash then v.to_h { |k, x| [ k.to_s, plain(x) ] }
      when Array then v.map { |x| plain(x) }
      when Time then Timestamps.format(v)
      when Date then v.iso8601
      else v
      end
    end

    def openapi = @openapi ||= load_yaml(read("openapi.yaml")).freeze
    def openapi_json = @openapi_json ||= JSON.generate(openapi).freeze
    def problems = @problems ||= load_yaml(read("problems.yaml"))
    def seed = @seed ||= JSON.parse(read("seed-v1.json"))
  end

  # Validates request bodies against #/components/schemas/<Name> of the embedded OpenAPI. It
  # interprets the JSON Schema subset the contract uses (type, required, properties,
  # additionalProperties, lengths, ranges, pattern, enum, const, format, items, minItems,
  # uniqueItems, minProperties, oneOf, $ref) and maps failures the way the reference oracle does:
  # one JSON Pointer per field and a keyword-based message key. Email is a shape check, so reserved
  # test domains such as aforo.example are valid (issue #8).
  module Validator
    EMAIL = /\A[^@\s]+@[^@\s]+\.[^@\s]+\z/
    UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
    URI_CHARS = /\A[A-Za-z0-9\-._~:\/?#\[\]@!$&'()*+,;=%]*\z/

    module_function

    def schemas = Contract.openapi.dig("components", "schemas")

    # RFC 3986 absolute URI with an authority; an IRI such as https://Ï is not a URI.
    def uri?(s)
      return false unless URI_CHARS.match?(s) && s.include?("://")
      return false if s.scan(/%(.{0,2})/).any? { |(hex)| !hex.match?(/\A\h\h\z/) }
      u = URI.parse(s)
      u.absolute? && u.host.present?
    rescue URI::InvalidURIError
      false
    end

    def errors(schema_name, instance)
      out = []
      check(schemas.fetch(schema_name), instance, "", out)
      out.uniq.sort_by(&:field)
    end

    def escape(token) = token.gsub("~", "~0").gsub("/", "~1")

    def resolve(schema)
      while (ref = schema["$ref"])
        schema = schemas.fetch(ref.delete_prefix("#/components/schemas/"))
      end
      schema
    end

    def type_of(v)
      case v
      when nil then "null"
      when Hash then "object"
      when Array then "array"
      when true, false then "boolean"
      when String then "string"
      when Integer then "integer"
      when Float then v.finite? && v == v.floor ? "integer" : "number"
      else "unknown"
      end
    end

    def type_matches?(type, actual)
      Array(type).any? { |t| t == actual || (t == "number" && actual == "integer") }
    end

    def check(schema, v, path, out)
      schema = resolve(schema)
      if (one_of = schema["oneOf"])
        passing = one_of.count { |s| e = []; check(s, v, path, e); e.empty? }
        out << FieldError.new(path, "invalid") if passing != 1
        return
      end
      if schema.key?("type") && !type_matches?(schema["type"], type_of(v))
        out << FieldError.new(path, "type")
        return
      end
      out << FieldError.new(path, "enum") if schema.key?("enum") && !schema["enum"].include?(v)
      out << FieldError.new(path, "enum") if schema.key?("const") && schema["const"] != v
      case v
      when Hash then check_object(schema, v, path, out)
      when Array
        out << FieldError.new(path, "length") if schema["minItems"] && v.length < schema["minItems"]
        out << FieldError.new(path, "unique") if schema["uniqueItems"] && v.uniq.length != v.length
        v.each_with_index { |x, i| check(schema["items"], x, "#{path}/#{i}", out) } if schema["items"].is_a?(Hash)
      when String then check_string(schema, v, path, out)
      when Integer, Float
        min = schema["minimum"]
        max = schema["maximum"]
        out << FieldError.new(path, "range") if (min && v < min) || (max && v > max)
      end
    end

    def check_object(schema, o, path, out)
      props = schema["properties"]
      Array(schema["required"]).each { |r| out << FieldError.new("#{path}/#{escape(r)}", "required") unless o.key?(r) }
      out << FieldError.new(path, "empty") if schema["minProperties"] && o.length < schema["minProperties"]
      o.each do |key, value|
        if props&.key?(key)
          check(props[key], value, "#{path}/#{escape(key)}", out)
        elsif schema["additionalProperties"] == false
          out << FieldError.new("#{path}/#{escape(key)}", "unknown")
        end
      end
    end

    # ECMAScript ^ and $ anchor the whole string; Ruby's anchor lines, so they become \A and \z.
    def pattern(source)
      (@patterns ||= {})[source] ||= Regexp.new(source.sub(/\A\^/, "\\A").sub(/\$\z/, "\\z"), timeout: 0.1)
    end

    def check_string(schema, s, path, out)
      length = s.grapheme_clusters.length
      out << FieldError.new(path, "length") if (schema["minLength"] && length < schema["minLength"]) || (schema["maxLength"] && length > schema["maxLength"])
      out << FieldError.new(path, "pattern") if schema["pattern"] && !pattern(schema["pattern"]).match?(s)
      ok = case schema["format"]
      when "email" then EMAIL.match?(s)
      when "uuid" then UUID.match?(s)
      when "date-time" then !Timestamps.parse?(s).nil?
      when "uri" then uri?(s)
      else true
      end
      out << FieldError.new(path, "format") unless ok
    rescue Regexp::TimeoutError
      out << FieldError.new(path, "pattern")
    end
  end
end
