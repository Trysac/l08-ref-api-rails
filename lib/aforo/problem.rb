module Aforo
  # One field error; key selects the localized message (RN-14).
  FieldError = Data.define(:field, :key)

  # An error rendered as application/problem+json (RFC 9457). Control flow, not a public API.
  class Problem < StandardError
    attr_reader :code, :errors, :headers, :detail

    def initialize(code, errors: [], headers: {}, detail: nil)
      super(code)
      @code = code
      @errors = errors
      @headers = headers
      @detail = detail
    end

    def self.not_found = new("not-found")
    def self.forbidden = new("forbidden")
    def self.invalid(field, key) = new("validation-failed", errors: [ FieldError.new(field, key) ])
    def self.malformed(param, key) = new("malformed-request", errors: [ FieldError.new(param, key) ])
  end

  # The problem catalog (contract/problems.yaml) and RN-14 language negotiation.
  class ProblemCatalog
    USED_CODES = %w[
      malformed-request idempotency-key-required invalid-cursor unauthorized invalid-credentials
      refresh-reused forbidden not-found method-not-allowed email-taken slug-taken member-exists
      last-owner booking-exists event-full event-not-bookable invalid-transition capacity-below-taken
      event-not-editable cancellation-window-closed check-in-window-closed idempotency-in-progress
      precondition-failed precondition-required payload-too-large validation-failed
      idempotency-mismatch rate-limited internal-error
    ].freeze

    FIELD_MESSAGES = {
      "required" => [ "This field is required", "Este campo es obligatorio" ],
      "unknown" => [ "Unknown property", "Propiedad desconocida" ],
      "type" => [ "Wrong type", "Tipo incorrecto" ],
      "format" => [ "Invalid format", "Formato no válido" ],
      "range" => [ "Value out of range", "Valor fuera de rango" ],
      "length" => [ "Invalid length", "Longitud no válida" ],
      "empty" => [ "At least one property is required", "Se requiere al menos una propiedad" ],
      "pattern" => [ "Does not match the expected pattern", "No coincide con el patrón esperado" ],
      "enum" => [ "Value not allowed", "Valor no permitido" ],
      "unique" => [ "Items must be unique", "Los elementos deben ser únicos" ],
      "invalid" => [ "Invalid value", "Valor no válido" ],
      "start_future" => [ "start must be in the future", "start debe estar en el futuro" ],
      "start_before_end" => [ "start must be before end", "start debe ser anterior a end" ],
      "venue_unknown" => [ "Unknown venue", "Sede desconocida" ],
      "timezone" => [ "Unknown time zone", "Zona horaria desconocida" ],
      "user_unknown" => [ "No user with this email", "No existe un usuario con este correo" ],
      "url_private" => [ "URL resolves to a private or loopback address", "La URL apunta a una dirección privada o local" ]
    }.freeze

    def initialize(catalog)
      @type_base = catalog.fetch("typeBase")
      @entries = catalog.fetch("problems").to_h do |p|
        [ p.fetch("code"), [ Integer(p.fetch("status")), p.dig("title", "en"), p.dig("title", "es") ] ]
      end
      missing = USED_CODES.reject { |c| @entries.key?(c) }
      raise "problems.yaml lacks: #{missing.join(', ')}" if missing.any? # fail at start, not at run time
    end

    def status(code) = @entries.fetch(code)[0]

    def self.field_message(key, lang)
      m = FIELD_MESSAGES.fetch(key) { FIELD_MESSAGES.fetch("invalid") }
      lang == "es" ? m[1] : m[0]
    end

    # The problem body, in the field order of the oracle and the other twins.
    def render(problem, lang, path, trace_id)
      status, en, es = @entries.fetch(problem.code)
      body = { "type" => @type_base + problem.code, "title" => lang == "es" ? es : en, "status" => status }
      body["detail"] = problem.detail if problem.detail.present?
      body["instance"] = path if path.present?
      body["code"] = problem.code
      if problem.errors.any?
        body["errors"] = problem.errors.map { |f| { "field" => f.field, "message" => self.class.field_message(f.key, lang) } }
      end
      body["traceId"] = trace_id
      JSON.generate(body)
    end

    # es or en from Accept-Language: highest q first, ties keep header order, q=0 skipped, the
    # primary subtag decides; default en (the reference oracle's rule, issue #18).
    def self.negotiate(header)
      return "en" if header.blank?
      ranked = header.split(",").each_with_index.filter_map do |part, index|
        pieces = part.strip.split(";")
        tag = pieces[0].to_s.strip.downcase
        q = 1.0
        pieces.drop(1).each do |param|
          k, v = param.strip.split("=", 2)
          next unless k&.strip == "q"
          q = Float(v.to_s.strip, exception: false) || 0.0
        end
        [ q, index, tag ] if tag.present? && q > 0
      end
      ranked.sort_by { |q, index, _| [ -q, index ] }.each do |_, _, tag|
        primary = tag.split("-").first
        return primary if %w[es en].include?(primary)
      end
      "en"
    end
  end
end
