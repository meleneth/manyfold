#pragma once
#include "manyfold/bundle.hpp"
#include "manyfold/animation/archive_format.hpp"
#include <ozz/animation/runtime/animation.h>
#include <ozz/animation/runtime/skeleton.h>
#include <ozz/animation/runtime/sampling_job.h>
#include <ozz/animation/runtime/blending_job.h>
#include <ozz/animation/runtime/local_to_model_job.h>
#include <ozz/base/containers/string_archive.h>
#include <ozz/base/io/archive.h>
#include <ozz/base/io/stream.h>
#include <ozz/base/maths/math_archive.h>
#include <ozz/base/maths/soa_transform.h>
#include <ozz/base/maths/simd_math.h>
#include <ozz/base/maths/transform.h>
#include <string>
#include <cmath>
namespace manyfold {
struct Socket { std::string name; std::uint32_t joint; ozz::math::Transform local; };
struct Clip {
  std::string role, layer;
  bool loop{}, additive{};
  float rate{}, transition{};
  std::vector<std::pair<std::uint32_t,float>> mask;
  std::vector<std::pair<std::string,float>> markers;
  ozz::animation::Animation motion;
};
struct Rig {
  std::string name;
  ozz::animation::Skeleton skeleton;
  std::vector<Socket> sockets;
  std::vector<Clip> clips;
  const Clip& clip(std::string_view id) const {
    for(auto& c:clips) if(c.motion.name()==id) return c;
    throw std::runtime_error("unknown clip");
  }
};
namespace detail {
inline Rig read_rig(ozz::io::IArchive& a) {
  Rig r; ozz::string name; a>>name; r.name=name.c_str();
  if(!a.TestTag<ozz::animation::Skeleton>()) throw std::runtime_error("missing skeleton");
  a>>r.skeleton;
  std::uint32_t sockets{},clips{}; a>>sockets; a>>clips;
  if(r.skeleton.num_joints()<=0 || sockets>1000000 || clips>1000000) throw std::runtime_error("invalid rig counts");
  for(std::uint32_t i=0;i<sockets;++i) {
    Socket s; a>>name; s.name=name.c_str(); a>>s.joint; a>>s.local;
    if(s.joint>=static_cast<unsigned>(r.skeleton.num_joints())) throw std::runtime_error("invalid socket");
    r.sockets.push_back(std::move(s));
  }
  for(std::uint32_t i=0;i<clips;++i) {
    auto& c=r.clips.emplace_back();
    a>>name; c.role=name.c_str(); a>>name; c.layer=name.c_str();
    a>>c.loop; a>>c.additive; a>>c.rate; a>>c.transition;
    std::uint32_t masks{},markers{}; a>>masks; a>>markers;
    if(masks>static_cast<unsigned>(r.skeleton.num_joints()) || markers>1000000 ||
       !std::isfinite(c.rate) || c.rate<=0 || !std::isfinite(c.transition) || c.transition<0)
      throw std::runtime_error("invalid clip metadata");
    for(std::uint32_t j=0;j<masks;++j) {
      std::uint32_t joint{}; float weight{}; a>>joint; a>>weight;
      if(joint>=static_cast<unsigned>(r.skeleton.num_joints()) || !(weight>=0 && weight<=1)) throw std::runtime_error("invalid mask");
      c.mask.emplace_back(joint,weight);
    }
    for(std::uint32_t j=0;j<markers;++j) { float time{}; a>>name; a>>time; c.markers.emplace_back(name.c_str(),time); }
    if(!a.TestTag<ozz::animation::Animation>()) throw std::runtime_error("missing animation");
    a>>c.motion;
    if(c.motion.num_tracks()!=r.skeleton.num_joints() || !(c.motion.duration()>0)) throw std::runtime_error("invalid animation");
  }
  return r;
}
} // namespace detail

// Accepts trusted cooker output. Ozz's own deserializer is not a hostile-input validator.
// Each returned rig owns its decoded data.
inline std::vector<Rig> decode_rig_archive(std::span<const std::byte> bytes) {
  if (bytes.size() < 13) throw std::runtime_error("missing Manyfold rig archive header");
  ozz::io::MemoryStream stream;
  if (stream.Write(bytes.data(), bytes.size()) != bytes.size() ||
      stream.Seek(0, ozz::io::Stream::kSet) != 0)
    throw std::runtime_error("invalid rig stream");

  ozz::io::IArchive archive(&stream);
  std::uint32_t magic{}, version{}, count{};
  archive >> magic;
  archive >> version;
  archive >> count;
  if (magic != animation::archive::magic || version != animation::archive::version || count > 1'000'000)
    throw std::runtime_error("incompatible Manyfold rig archive version");

  std::vector<Rig> rigs;
  rigs.reserve(count);
  for (std::uint32_t i = 0; i < count; ++i) rigs.push_back(detail::read_rig(archive));
  return rigs;
}

inline Rig decode_rig(const Payload& payload) {
  auto rigs = decode_rig_archive(payload.bytes());
  if (rigs.size() != 1) throw std::runtime_error("expected one cooked rig");
  return std::move(rigs.front());
}

class PoseSampler {
  const Rig& rig_;
  ozz::animation::SamplingJob::Context a_,b_;
  std::vector<ozz::math::SoaTransform> first_,second_,blended_;
  std::vector<ozz::math::Float4x4> models_;
  void sample(const Clip& c,float ratio,ozz::animation::SamplingJob::Context& ctx,
              std::vector<ozz::math::SoaTransform>& output) {
    if(c.additive) throw std::runtime_error("base sampler requires base clip");
    ozz::animation::SamplingJob job;
    job.animation=&c.motion; job.context=&ctx; job.ratio=ratio; job.output=ozz::make_span(output);
    if(!job.Run()) throw std::runtime_error("sampling failed");
  }
public:
  explicit PoseSampler(const Rig& rig):rig_(rig),a_(rig.skeleton.num_joints()),b_(rig.skeleton.num_joints()),
    first_(rig.skeleton.num_soa_joints()),second_(first_.size()),blended_(first_.size()),models_(rig.skeleton.num_joints()) {}
  std::span<const ozz::math::Float4x4> evaluate(const Clip& a,const Clip& b,float phase,float blend) {
    if(!(phase>=0 && phase<=1 && blend>=0 && blend<=1)) throw std::runtime_error("invalid sampling range");
    sample(a,phase,a_,first_); sample(b,phase,b_,second_);
    ozz::animation::BlendingJob::Layer layers[2];
    layers[0].transform=ozz::make_span(first_); layers[0].weight=1-blend;
    layers[1].transform=ozz::make_span(second_); layers[1].weight=blend;
    ozz::animation::BlendingJob job;
    job.layers=ozz::make_span(layers); job.rest_pose=rig_.skeleton.joint_rest_poses(); job.output=ozz::make_span(blended_);
    if(!job.Run()) throw std::runtime_error("blend failed");
    ozz::animation::LocalToModelJob model;
    model.skeleton=&rig_.skeleton; model.input=ozz::make_span(blended_); model.output=ozz::make_span(models_);
    if(!model.Run()) throw std::runtime_error("pose conversion failed");
    return models_;
  }
};
}
