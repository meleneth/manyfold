#include "manyfold/animation/archive_format.hpp"

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <locale>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

#include <ozz/animation/offline/animation_builder.h>
#include <ozz/animation/offline/animation_optimizer.h>
#include <ozz/animation/offline/raw_animation.h>
#include <ozz/animation/offline/raw_skeleton.h>
#include <ozz/animation/offline/skeleton_builder.h>
#include <ozz/animation/runtime/animation.h>
#include <ozz/animation/runtime/skeleton.h>
#include <ozz/base/containers/string_archive.h>
#include <ozz/base/io/archive.h>
#include <ozz/base/io/stream.h>
#include <ozz/base/maths/math_archive.h>

namespace {
namespace format = manyfold::animation::archive;
namespace offline = ozz::animation::offline;

class Reader {
  std::ifstream input_;
public:
  std::string where;
  explicit Reader(const char* file) : input_(file), where(file) {
    input_.imbue(std::locale::classic());
    if (!input_) fail("cannot open rig definitions");
  }

  [[noreturn]] void fail(std::string_view reason) const {
    throw std::runtime_error(where + ": " + std::string(reason));
  }

  template<class T> T read() {
    T result{};
    if (!(input_ >> result)) fail("invalid or truncated rig definitions");
    return result;
  }

  std::uint32_t count(std::uint32_t limit) {
    const auto result = read<std::uint32_t>();
    if (result > limit) fail("record count out of range");
    return result;
  }

  ozz::math::Float3 vector() { return {read<float>(), read<float>(), read<float>()}; }
  ozz::math::Quaternion quaternion() {
    return {read<float>(), read<float>(), read<float>(), read<float>()};
  }
  ozz::math::Transform transform() { return {vector(), quaternion(), vector()}; }
};

struct Joint {
  ozz::string name;
  ozz::string parent;
  ozz::math::Transform local;
};

void build_children(offline::RawSkeleton::Joint::Children& out, const std::vector<Joint>& joints,
                    const ozz::string& parent, std::size_t depth, const Reader& reader) {
  if (depth > joints.size()) reader.fail("cyclic joint hierarchy");
  for (const auto& joint : joints) {
    if (joint.parent != parent) continue;
    auto& child = out.emplace_back();
    child.name = joint.name;
    child.transform = joint.local;
    build_children(child.children, joints, joint.name, depth + 1, reader);
  }
}

std::uint32_t joint_index(const ozz::animation::Skeleton& skeleton, const ozz::string& name,
                          const Reader& reader) {
  const auto names = skeleton.joint_names();
  const auto found = std::find_if(names.begin(), names.end(),
      [&](const char* candidate) { return name == candidate; });
  if (found == names.end()) reader.fail("unknown joint " + std::string(name.c_str()));
  return static_cast<std::uint32_t>(found - names.begin());
}

template<class Keys, class ReadValue>
void read_keys(Reader& reader, Keys& keys, ReadValue value) {
  const auto count = reader.count(1'000'000);
  keys.reserve(count);
  for (std::uint32_t i = 0; i < count; ++i) {
    const auto time = reader.read<float>();
    keys.push_back({time, (reader.*value)()});
  }
}

void compile_clip(Reader& reader, ozz::io::OArchive& archive,
                  const ozz::animation::Skeleton& skeleton, const std::vector<Joint>& joints) {
  offline::RawAnimation raw;
  raw.name = reader.read<ozz::string>();
  reader.where = std::string("clip ") + raw.name.c_str();
  const auto role = reader.read<ozz::string>();
  const auto layer = reader.read<ozz::string>();
  raw.duration = reader.read<float>();
  const bool loop = reader.count(1) != 0;
  const bool additive = reader.count(1) != 0;
  const auto rate = reader.read<float>();
  const auto transition = reader.read<float>();
  if (!(raw.duration > 0 && rate > 0 && transition >= 0) ||
      !std::isfinite(raw.duration) || !std::isfinite(rate) || !std::isfinite(transition))
    reader.fail("invalid clip timing");
  const auto masks = reader.count(static_cast<std::uint32_t>(joints.size()));
  const auto markers = reader.count(1'000'000);

  archive << role;
  archive << layer;
  archive << loop;
  archive << additive;
  archive << rate;
  archive << transition;
  archive << masks;
  archive << markers;
  for (std::uint32_t i = 0; i < masks; ++i) {
    const auto joint = joint_index(skeleton, reader.read<ozz::string>(), reader);
    archive << joint;
    archive << reader.read<float>();
  }
  for (std::uint32_t i = 0; i < markers; ++i) {
    const auto marker = reader.read<ozz::string>();
    archive << marker;
    archive << reader.read<float>();
  }

  raw.tracks.resize(joints.size());
  for (const auto& joint : joints) {
    auto& track = raw.tracks[joint_index(skeleton, joint.name, reader)];
    read_keys(reader, track.translations, &Reader::vector);
    read_keys(reader, track.rotations, &Reader::quaternion);
    read_keys(reader, track.scales, &Reader::vector);
  }
  if (!raw.Validate()) reader.fail("ozz rejected the raw animation");
  offline::RawAnimation optimized;
  // Base optimization uses the bind skeleton's hierarchy. Already-relative
  // additive keys go straight through the same compressed runtime builder.
  if (!additive && !offline::AnimationOptimizer{}(raw, skeleton, &optimized))
    reader.fail("ozz could not optimize the clip");
  const auto animation = offline::AnimationBuilder{}(additive ? raw : optimized);
  if (!animation) reader.fail("ozz could not build the clip");
  archive << *animation;
}

void compile_rig(Reader& reader, ozz::io::OArchive& archive) {
  const auto name = reader.read<ozz::string>();
  reader.where = std::string("rig ") + name.c_str();
  const auto joint_count = reader.count(ozz::animation::Skeleton::kMaxJoints);
  const auto socket_count = reader.count(1'000'000);
  const auto clip_count = reader.count(1'000'000);
  std::vector<Joint> joints;
  joints.reserve(joint_count);
  for (std::uint32_t i = 0; i < joint_count; ++i)
    joints.push_back({reader.read<ozz::string>(), reader.read<ozz::string>(), reader.transform()});
  offline::RawSkeleton raw;
  build_children(raw.roots, joints, "-", 0, reader);
  if (raw.roots.size() != 1 || raw.num_joints() != static_cast<int>(joint_count))
    reader.fail("invalid skeleton hierarchy");
  const auto skeleton = offline::SkeletonBuilder{}(raw);
  if (!skeleton) reader.fail("ozz could not build the skeleton");
  archive << name;
  archive << *skeleton;
  archive << socket_count;
  archive << clip_count;
  for (std::uint32_t i = 0; i < socket_count; ++i) {
    const auto socket = reader.read<ozz::string>();
    const auto joint = joint_index(*skeleton, reader.read<ozz::string>(), reader);
    archive << socket;
    archive << joint;
    archive << reader.transform();
  }
  for (std::uint32_t i = 0; i < clip_count; ++i) compile_clip(reader, archive, *skeleton, joints);
}

void compile(const char* definitions, const char* output) {
  Reader reader{definitions};
  const auto signature = reader.read<std::string>();
  if ((signature != "manyfold_rigs" && signature != "fairlanes_rigs") || reader.read<std::uint32_t>() != format::version)
    reader.fail("unsupported rig definitions version");
  const auto rigs = reader.count(1'000'000);
  const auto partial = std::string(output) + ".tmp";
  {
    ozz::io::File file{partial.c_str(), "wb"};
    if (!file.opened()) throw std::runtime_error("cannot open " + partial);
    ozz::io::OArchive archive{&file, ozz::kLittleEndian};
    archive << format::magic;
    archive << format::version;
    archive << rigs;
    for (std::uint32_t i = 0; i < rigs; ++i) compile_rig(reader, archive);
  }
  std::filesystem::rename(partial, output);
}
}

int main(int argc, char** argv) {
  if (argc != 3) {
    std::cerr << "usage: manyfold_animation_compiler DEFINITIONS OUTPUT\n";
    return 2;
  }
  try {
    compile(argv[1], argv[2]);
  } catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
  }
}
