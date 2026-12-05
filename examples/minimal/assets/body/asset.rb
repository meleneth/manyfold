asset :mesh, :body
asset :model, :wolf, depends_on: ["mesh:body"]
asset_set :woodland, includes: ["model:wolf"]
