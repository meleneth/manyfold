#include "common.hpp"
#include "demo_rigs_bytes.hpp"
#include <algorithm>
#include <iostream>
#include <cmath>
void require(bool ok,const char* message) { if(!ok) throw std::runtime_error(message); }
int main(int argc,char** argv) try {
  require(argc==2,"external bundle required");
  namespace ids=fixture::ids;
  auto a=fixture::bundle(fixture::embedded());
  auto b=fixture::bundle(fixture::external(argv[1]));
  auto equal=[&](auto id) {
    auto x=a.resolve(id),y=b.resolve(id);
    require(std::ranges::equal(x.bytes(),y.bytes()),"storage mismatch");
  };
  equal(ids::mesh::id_body); equal(ids::mesh::id_sword);
  equal(ids::texture::id_grey); equal(ids::texture::id_red); equal(ids::texture::id_steel);
  equal(ids::rig::id_creature);
  require(manyfold::decode_mesh(a.resolve(ids::mesh::id_body)).size()==6,"body geometry");
  auto image=manyfold::decode_image(a.resolve(ids::texture::id_grey));
  require(image.width==2 && image.height==2,"image size");
  require(!std::ranges::equal(image.pixels(),manyfold::decode_image(a.resolve(ids::texture::id_red)).pixels()),"texture variants");
  auto rig=manyfold::decode_rig(a.resolve(ids::rig::id_creature));
  require(rig.skeleton.num_joints()==2 && rig.sockets.size()==1,"rig structure");
  const auto archive = manyfold::decode_rig_archive(std::as_bytes(std::span{demo_rigs_bytes}));
  require(archive.size() == 2, "multi-rig archive size");
  require(archive[0].name == "first" && archive[0].skeleton.num_joints() == 1, "first rig");
  require(archive[1].name == "second" && archive[1].skeleton.num_joints() == 2, "second rig");
  require(archive[1].sockets.size() == 1 && archive[1].sockets[0].joint == 1, "second rig socket");
  manyfold::PoseSampler sample(rig);
  auto angle=[&](float blend) {
    auto pose=sample.evaluate(rig.clip("idle"),rig.clip("wave"),0.5f,blend);
    float out[4]; ozz::math::StorePtrU(pose[1].cols[0],out);
    return std::atan2(out[1],out[0]);
  };
  auto idle=angle(0),wave=angle(1),mid=angle(0.5f);
  require(idle<mid && mid<wave,"blend between sampled endpoints");
  auto retained=[&]{auto local=fixture::bundle(fixture::embedded());return local.resolve(ids::mesh::id_body);}();
  require(retained.bytes().size()==192,"payload ownership");
  std::cout<<"Manyfold acceptance passed\n";
  return 0;
} catch(const std::exception& e) {std::cerr<<e.what()<<'\n';return 1;}
