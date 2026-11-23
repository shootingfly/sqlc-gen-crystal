require "pg"

module Example
  record Identifier, value : Int64
  record RecordId, value : Int64
  record ExternalId, value : Int64
  record DecimalValue, text : String
  record Document, value : JSON::Any
  record NumberList, values : Array(Int32?)
  record Email, value : String

  module IdentifierConverter
    def self.from_db(value : Int64) : Identifier
      Identifier.new(value)
    end

    def self.to_db(value : Identifier) : Int64
      value.value
    end
  end

  module RecordIdConverter
    def self.from_db(value : Int64) : RecordId
      RecordId.new(value)
    end

    def self.to_db(value : RecordId) : Int64
      value.value
    end
  end

  module ExternalIdConverter
    def self.from_db(value : Int64) : ExternalId
      ExternalId.new(value)
    end

    def self.to_db(value : ExternalId) : Int64
      value.value
    end
  end

  module DecimalConverter
    def self.from_db(value : PG::Numeric) : DecimalValue
      DecimalValue.new(value.to_s)
    end

    def self.to_db(value : DecimalValue) : String
      value.text
    end
  end

  module DocumentConverter
    def self.from_db(value : JSON::Any) : Document
      Document.new(value)
    end

    def self.to_db(value : Document) : String
      value.value.to_json
    end
  end

  module NumberListConverter
    def self.from_db(value : Array(Int32?)) : NumberList
      NumberList.new(value)
    end

    def self.to_db(value : NumberList) : Array(Int32?)
      value.values
    end
  end

  module EmailConverter
    def self.from_db(value : String) : Email
      Email.new(value)
    end

    def self.to_db(value : Email) : String
      value.value
    end
  end
end
