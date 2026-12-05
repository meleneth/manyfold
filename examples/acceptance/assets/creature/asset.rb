asset :mesh, :body, source: "body.obj"
asset :texture, :grey, source: "grey.png"
asset :texture, :red, source: "red.png"
skeleton :creature do
  bone :root
  bone :arm, parent: :root, translation: [0.5, 0, 0]
  socket :hand, bone: :arm, translation: [0.6, 0, 0]
end
animation :idle, rig: :creature, duration: 1000, loop: true do
  track :arm do
    keyframe 0, rotation: [0,0,-15]
    keyframe 500, rotation: [0,0,15]
    keyframe 1000, rotation: [0,0,-15]
  end
end
animation :wave, rig: :creature, duration: 1000, loop: true do
  track :arm do
    keyframe 0, rotation: [0,0,25]
    keyframe 500, rotation: [0,0,100]
    keyframe 1000, rotation: [0,0,25]
  end
end
asset_set :creature, includes: ["mesh:body", "texture:grey", "texture:red", "rig:creature"]
asset_set :armed, includes: ["set:creature", "mesh:sword", "texture:steel"]
