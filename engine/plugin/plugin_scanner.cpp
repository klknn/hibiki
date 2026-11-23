#include "engine/plugin/plugin_scanner.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <filesystem>
#include <future>
#include <iostream>
#include <thread>
#include <unordered_set>

#include "absl/log/log.h"
#include "engine/vst3/vst3_host.hpp"

namespace hibiki {

namespace {

bool hasVst3Extension(const std::string& name) {
  if (name.size() <= 5) return false;
  std::string ext = name.substr(name.size() - 5);
  std::transform(ext.begin(), ext.end(), ext.begin(), [](unsigned char c) {
    return static_cast<char>(std::tolower(c));
  });
  return ext == ".vst3";
}

std::string canonicalPathKey(const std::filesystem::path& p) {
  std::error_code ec;
  auto canon = std::filesystem::weakly_canonical(p, ec);
  if (!ec) return canon.string();
  return p.lexically_normal().string();
}

}  // namespace

std::vector<std::string> collectVst3Bundles(
    const std::vector<std::string>& dirs) {
  LOG(INFO) << "Collecting VST3 bundles from " << dirs.size() << " directories";
  std::vector<std::string> bundles;
  std::unordered_set<std::string> seen;
  for (const auto& dir : dirs) {
    LOG(INFO) << "Scanning directory: " << dir;
    std::error_code ec;
    if (!std::filesystem::is_directory(dir, ec)) {
      LOG(WARNING) << "Not a directory: " << dir << " (error: " << ec.message()
                   << ")";
      continue;
    }
    std::filesystem::recursive_directory_iterator it(
        dir, std::filesystem::directory_options::skip_permission_denied, ec);
    if (ec) {
      LOG(WARNING) << "Failed to iterate directory: " << dir
                   << " (error: " << ec.message() << ")";
      continue;
    }
    std::filesystem::recursive_directory_iterator end;
    while (it != end) {
      const auto& entry_path = it->path();
      std::string name = entry_path.filename().string();
      if (hasVst3Extension(name)) {
        // Never descend into .vst3 bundle internals (e.g. .vst3/Contents/).
        it.disable_recursion_pending();
        std::string key = canonicalPathKey(entry_path);
        if (seen.insert(key).second) {
          std::string path = entry_path.string();
          LOG(INFO) << "Found bundle: " << path;
          bundles.push_back(std::move(path));
        }
      } else {
        VLOG(1) << "Skipping non-vst3 file/directory: " << entry_path.string();
      }
      std::error_code inc_ec;
      it.increment(inc_ec);
      if (inc_ec) {
        LOG(WARNING) << "Skipping unreadable entry under " << dir
                     << " (error: " << inc_ec.message() << ")";
        break;
      }
    }
  }
  LOG(INFO) << "Total bundles found: " << bundles.size();
  return bundles;
}

void scanBundlesParallel(
    const std::vector<std::string>& bundles,
    std::function<std::vector<PluginDescription>(const std::string&)> scan_fn,
    std::function<void(const std::string& path,
                       const std::vector<PluginDescription>&)>
        on_bundle) {
  struct BundleResult {
    std::string path;
    std::vector<PluginDescription> plugins;
  };

  std::vector<std::future<BundleResult>> futures;
  for (const auto& bp : bundles) {
    futures.push_back(std::async(
        std::launch::async,
        [bp, &scan_fn]() -> BundleResult { return {bp, scan_fn(bp)}; }));
  }

  for (auto& f : futures) {
    auto br = f.get();
    on_bundle(br.path, br.plugins);
  }
}

std::vector<AsyncPluginCache::Entry> AsyncPluginCache::getNewEntries(
    size_t from_index) {
  std::lock_guard<std::mutex> lock(mu);
  if (from_index >= entries.size()) return {};
  return {entries.begin() + from_index, entries.end()};
}

void startPluginScan(AsyncPluginCache& cache) {
  std::thread([&cache]() {
    auto t0 = std::chrono::steady_clock::now();

    auto dirs = Vst3Plugin::getDefaultVst3Dirs();
    auto bundles = collectVst3Bundles(dirs);

    scanBundlesParallel(
        bundles,
        [](const std::string& bp) { return Vst3Plugin::listPlugins(bp); },
        [&cache](const std::string& path,
                 const std::vector<PluginDescription>& plugins) {
          std::lock_guard<std::mutex> lock(cache.mu);
          for (const auto& pd : plugins) {
            cache.entries.push_back({path, pd.name, pd.index});
          }
        });

    cache.complete.store(true);

    auto t1 = std::chrono::steady_clock::now();
    auto ms =
        std::chrono::duration_cast<std::chrono::milliseconds>(t1 - t0).count();
    std::lock_guard<std::mutex> lock(cache.mu);
    LOG(INFO) << "Plugin cache: " << cache.entries.size() << " plugins in "
              << ms << " ms (" << bundles.size() << " bundles)";
  }).detach();
}

}  // namespace hibiki
