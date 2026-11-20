require "../spec_helper"

describe SqlcGenCrystal::Names do
  it "handles reserved words, duplicate aliases and leading digits" do
    SqlcGenCrystal::Names.unique(["class", "user-id", "user_id", "user_id_2", "3d", ""], "column")
      .should eq(["class_", "user_id", "user_id_2", "user_id_2_2", "_3d", "column_6"])
  end
end
