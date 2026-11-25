require "./spec_helper"

describe "MySQL text decoding" do
  it "retains independent nullable text and binary values across rows and both protocols" do
    with_mysql do |_, tx|
      connection = tx.connection
      connection.exec("SET NAMES utf8mb4")
      connection.exec("CREATE TEMPORARY TABLE text_decode_values (id INT, tiny TINYTEXT, normal TEXT, medium MEDIUMTEXT, large LONGTEXT, binary_value BLOB) CHARACTER SET utf8mb4")
      text = "你好 😀 e\u0301\0尾"
      binary = Bytes[0xff, 0, 0xfe]
      connection.exec("INSERT INTO text_decode_values VALUES (1, NULL, NULL, NULL, NULL, NULL)")
      connection.exec("INSERT INTO text_decode_values VALUES (2, '', '', '', '', ?)", Bytes.empty)
      connection.exec("INSERT INTO text_decode_values VALUES (3, ?, ?, ?, ?, ?)", text, text, text, text, binary)
      {true, false}.each do |prepared|
        source = prepared ? connection : connection.unprepared
        rows = source.query_all("SELECT tiny, normal, medium, large, binary_value FROM text_decode_values ORDER BY id", as: {String?, String?, String?, String?, Bytes?})
        rows.should eq([
          {nil, nil, nil, nil, nil},
          {"", "", "", "", Bytes.empty},
          {text, text, text, text, binary},
        ])
        source.query_one("SELECT 'next result'", as: String).should eq("next result")
        rows.last[0].should eq(text)
        rows.last[4].should eq(binary)
      end
    end
  end
end
