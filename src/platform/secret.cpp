// SPDX-License-Identifier: MIT -- real collection-scoped Linux Secret Service.
#include "../../sdk/include/mine/secret_abi.h"
#include "../loader/loader.hpp"
#define SECRET_WITH_UNSTABLE 1
#define SECRET_API_SUBJECT_TO_CHANGE 1
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <glib/gstdio.h>
#include <libsecret/secret.h>
#include <mbedtls/gcm.h>
#include <mbedtls/platform_util.h>
#include <iterator>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <sys/file.h>
#include <sys/random.h>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>
#include <unordered_map>
#include <vector>

namespace {
using Bytes = std::vector<uint8_t>;
constexpr uint32_t requestMagic = 0x4d534931, resultMagic = 0x4d535231, payloadMagic = 0x4d4b5031;
constexpr auto operationTimeout = std::chrono::seconds(8);
constexpr char referenceAttribute[] = "mine-record-id";
constexpr uint32_t referenceReturns = MINE_SECRET_RETURN_PERSISTENT_REF | MINE_SECRET_RETURN_REF;
struct Failure {
  int status;
};
[[noreturn]] void fail(int status) { throw Failure{status}; }
uint32_t read32(const uint8_t *p) {
  return uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) | (uint32_t(p[3]) << 24);
}
uint64_t read64(const uint8_t *p) { return read32(p) | (uint64_t(read32(p + 4)) << 32); }
void put32(Bytes &b, uint32_t n) {
  for (unsigned i = 0; i < 4; i++)
    b.push_back(uint8_t(n >> (i * 8)));
}
void put64(Bytes &b, uint64_t n) {
  for (unsigned i = 0; i < 8; i++)
    b.push_back(uint8_t(n >> (i * 8)));
}
struct Field {
  uint32_t type;
  Bytes data;
};
struct Request {
  uint32_t op, flags;
  std::map<uint32_t, Field> fields;
  std::set<std::string> references;
};
std::string hexReference(const uint8_t *id) {
  static constexpr char digits[] = "0123456789abcdef";
  std::string result(2 * MINE_SECRET_REF_ID_SIZE, '\0');
  for (size_t i = 0; i < MINE_SECRET_REF_ID_SIZE; ++i) {
    result[i * 2] = digits[id[i] >> 4];
    result[i * 2 + 1] = digits[id[i] & 15];
  }
  return result;
}
bool ownerScoped(uint32_t flags) {
  return (flags & (MINE_SECRET_CLASS_INTERNET | MINE_SECRET_DATA_PROTECTION)) != 0;
}
int hexDigit(char digit) {
  if (digit >= '0' && digit <= '9') return digit - '0';
  if (digit >= 'a' && digit <= 'f') return digit - 'a' + 10;
  return -1;
}
void secureRandom(uint8_t *out, size_t size);
std::string newReference() {
  uint8_t id[MINE_SECRET_REF_ID_SIZE];
  secureRandom(id, sizeof(id));
  return hexReference(id);
}
struct IdentityAttribute {
  uint32_t key;
  uint32_t replacement;
  const char *name;
  const char *defaultValue;
};
constexpr IdentityAttribute genericIdentity[] = {
    {MINE_SECRET_ACCOUNT, MINE_SECRET_UPDATE_ACCOUNT, "account", ""},
    {MINE_SECRET_SERVICE, MINE_SECRET_UPDATE_SERVICE, "service", ""},
};
constexpr IdentityAttribute internetIdentity[] = {
    {MINE_SECRET_ACCOUNT, MINE_SECRET_UPDATE_ACCOUNT, "account", ""},
    {MINE_SECRET_SERVER, MINE_SECRET_UPDATE_SERVER, "server", ""},
    {MINE_SECRET_SECURITY_DOMAIN, MINE_SECRET_UPDATE_SECURITY_DOMAIN, "security-domain", ""},
    {MINE_SECRET_PROTOCOL, MINE_SECRET_UPDATE_PROTOCOL, "protocol", ""},
    {MINE_SECRET_AUTHENTICATION, MINE_SECRET_UPDATE_AUTHENTICATION, "authentication", "dflt"},
    {MINE_SECRET_PORT, MINE_SECRET_UPDATE_PORT, "port", "0"},
    {MINE_SECRET_PATH, MINE_SECRET_UPDATE_PATH, "path", ""},
};
std::string text(const Field &f) {
  if (f.type == MINE_SECRET_UTF8 && f.data.empty())
    return {};
  if (f.type != MINE_SECRET_UTF8 || std::find(f.data.begin(), f.data.end(), 0) != f.data.end() ||
      !g_utf8_validate(reinterpret_cast<const char *>(f.data.data()), f.data.size(), nullptr))
    fail(MINE_SECRET_PARAM);
  return std::string(f.data.begin(), f.data.end());
}
uint16_t port(const Field &f) {
  if (f.type != MINE_SECRET_UINT16 || f.data.size() != 2)
    fail(MINE_SECRET_PARAM);
  return uint16_t(f.data[0]) | (uint16_t(f.data[1]) << 8);
}
Request decode(const uint8_t *p, uint64_t length) {
  if (!p || length < 16 || length > SIZE_MAX || read32(p) != requestMagic)
    fail(MINE_SECRET_PARAM);
  Request r{read32(p + 4), read32(p + 8), {}, {}};
  uint32_t count = read32(p + 12);
  p += 16;
  length -= 16;
  if (r.op < MINE_SECRET_ADD || r.op > MINE_SECRET_DELETE || (r.flags & ~MINE_SECRET_FLAGS_MASK))
    fail(MINE_SECRET_PARAM);
  bool internet = (r.flags & MINE_SECRET_CLASS_INTERNET) != 0;
  for (uint32_t i = 0; i < count; i++) {
    if (length < 16)
      fail(MINE_SECRET_PARAM);
    uint32_t key = read32(p), type = read32(p + 4);
    uint64_t size = read64(p + 8);
    p += 16;
    length -= 16;
    if (key < 1 || key > MINE_SECRET_PERSISTENT_REF ||
        (!internet && key >= MINE_SECRET_SERVER && key <= MINE_SECRET_PATH) ||
        size > length || r.fields.count(key))
      fail(MINE_SECRET_PARAM);
    if (key >= MINE_SECRET_UPDATE_ACCOUNT && key <= MINE_SECRET_UPDATE_PATH &&
        (r.op != MINE_SECRET_UPDATE || (internet && key == MINE_SECRET_UPDATE_SERVICE) ||
         (!internet && key >= MINE_SECRET_UPDATE_SERVER)))
      fail(MINE_SECRET_PARAM);
    r.fields.emplace(key, Field{type, Bytes(p, p + size)});
    p += size;
    length -= size;
  }
  if (length)
    fail(MINE_SECRET_PARAM);
  if (r.fields.count(MINE_SECRET_MATCH_GENERIC) && r.op != MINE_SECRET_UPDATE)
    fail(MINE_SECRET_PARAM);
  if (r.fields.count(MINE_SECRET_MATCH_LABEL) && r.op != MINE_SECRET_UPDATE)
    fail(MINE_SECRET_PARAM);
  for (const auto &[key, f] : r.fields) {
    if (internet && (key == MINE_SECRET_SERVICE || key == MINE_SECRET_GENERIC ||
                     key == MINE_SECRET_MATCH_GENERIC))
      fail(MINE_SECRET_PARAM);
    if (key == MINE_SECRET_PERSISTENT_REF) {
      if (r.op == MINE_SECRET_ADD || f.type != MINE_SECRET_BYTES || f.data.empty() ||
          f.data.size() % MINE_SECRET_REF_SIZE)
        fail(MINE_SECRET_PARAM);
      for (size_t i = 0; i < f.data.size(); i += MINE_SECRET_REF_SIZE) {
        const auto *token = f.data.data() + i;
        if (read32(token) != mine_secret_reference_tag(r.flags)) fail(MINE_SECRET_PARAM);
        r.references.insert(hexReference(token + 4));
      }
    } else if (key == MINE_SECRET_PORT || key == MINE_SECRET_UPDATE_PORT)
      (void)port(f);
    else if (key == MINE_SECRET_ACCOUNT || key == MINE_SECRET_SERVICE || key == MINE_SECRET_ACCESSIBLE ||
             key == MINE_SECRET_ACCESS_GROUP || key >= MINE_SECRET_SERVER)
      (void)text(f);
    else if (key == MINE_SECRET_SYNCHRONIZABLE) {
      if (f.type != MINE_SECRET_BOOLEAN || f.data.size() != 1 || f.data[0] > 1)
        fail(MINE_SECRET_PARAM);
    } else if (f.type != MINE_SECRET_BYTES)
      fail(MINE_SECRET_PARAM);
  }
  if (r.fields.count(MINE_SECRET_ACCESS_GROUP))
    fail(MINE_SECRET_ENTITLEMENT);
  if (auto it = r.fields.find(MINE_SECRET_SYNCHRONIZABLE);
      it != r.fields.end() && it->second.data[0])
    fail(MINE_SECRET_UNSUPPORTED);
  if (auto it = r.fields.find(MINE_SECRET_ACCESSIBLE);
      it != r.fields.end() && text(it->second) != "ak")
    fail(MINE_SECRET_UNSUPPORTED);
  if ((r.op == MINE_SECRET_COPY || r.op == MINE_SECRET_DELETE) && r.fields.count(MINE_SECRET_DATA))
    fail(MINE_SECRET_PARAM);
  if (internet && r.op == MINE_SECRET_ADD) {
    auto server = r.fields.find(MINE_SECRET_SERVER);
    if (server == r.fields.end() || server->second.data.empty())
      fail(MINE_SECRET_PARAM);
  }
  if (auto server = r.fields.find(MINE_SECRET_UPDATE_SERVER);
      server != r.fields.end() && server->second.data.empty())
    fail(MINE_SECRET_PARAM);
  return r;
}
void putField(Bytes &out, uint32_t key, uint32_t type, const Bytes &b) {
  put32(out, key);
  put32(out, type);
  put64(out, b.size());
  out.insert(out.end(), b.begin(), b.end());
}
void appendReference(Bytes &fields, const std::string &reference, uint32_t flags) {
  if (reference.size() != 2 * MINE_SECRET_REF_ID_SIZE) fail(MINE_SECRET_DECODE);
  Bytes token;
  token.reserve(MINE_SECRET_REF_SIZE);
  put32(token, mine_secret_reference_tag(flags));
  for (size_t i = 0; i < reference.size(); i += 2) {
    int hi = hexDigit(reference[i]), lo = hexDigit(reference[i + 1]);
    if (hi < 0 || lo < 0) fail(MINE_SECRET_DECODE);
    token.push_back(uint8_t(hi * 16 + lo));
  }
  putField(fields, MINE_SECRET_PERSISTENT_REF, MINE_SECRET_BYTES, token);
}
Bytes bytes(const std::string &s) { return Bytes(s.begin(), s.end()); }
template <typename T> struct ObjectFree {
  void operator()(T *p) const {
    if (p)
      g_object_unref(p);
  }
};
template <typename T> using Object = std::unique_ptr<T, ObjectFree<T>>;
struct Error {
  GError *value = nullptr;
  ~Error() {
    if (value)
      g_error_free(value);
  }
  GError **out() { return &value; }
};
int errorStatus(const GError *e) {
  if (e && (g_error_matches(e, SECRET_ERROR, SECRET_ERROR_IS_LOCKED) ||
            g_error_matches(e, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED)))
    return MINE_SECRET_LOCKED;
  return MINE_SECRET_UNAVAILABLE;
}
// Suppress libsecret's automatic UI prompting. An operation that needs user
// interaction must return a real error, never pretend the collection unlocked.
struct MineNoPromptService {
  SecretService parent;
};
struct MineNoPromptServiceClass {
  SecretServiceClass parent;
};
G_DEFINE_TYPE(MineNoPromptService, mine_no_prompt_service, SECRET_TYPE_SERVICE)
void dismissOwnedPrompt(SecretPrompt *prompt, GCancellable *cancel) {
  // The prompt belongs to the create operation being declined, not an
  // existing user's prompt/collection. Release its server-side request too.
  GError *error = nullptr;
  GVariant *reply = g_dbus_proxy_call_sync(G_DBUS_PROXY(prompt), "Dismiss", nullptr,
                                           G_DBUS_CALL_FLAGS_NO_AUTO_START, 1000, cancel, &error);
  if (reply)
    g_variant_unref(reply);
  if (error)
    g_error_free(error);
}
GVariant *noPrompt(SecretService *, SecretPrompt *prompt, GCancellable *cancel,
                   const GVariantType *, GError **error) {
  dismissOwnedPrompt(prompt, cancel);
  g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED,
                      "Mine Secret Service interaction is disabled");
  return nullptr;
}
void noPromptAsync(SecretService *service, SecretPrompt *prompt, const GVariantType *,
                   GCancellable *cancel, GAsyncReadyCallback callback, gpointer user) {
  dismissOwnedPrompt(prompt, cancel);
  GTask *task = g_task_new(service, cancel, callback, user);
  g_task_return_new_error(task, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED,
                          "Mine Secret Service interaction is disabled");
  g_object_unref(task);
}
GVariant *noPromptFinish(SecretService *, GAsyncResult *result, GError **error) {
  return static_cast<GVariant *>(g_task_propagate_pointer(G_TASK(result), error));
}
void mine_no_prompt_service_class_init(MineNoPromptServiceClass *klass) {
  auto *service = SECRET_SERVICE_CLASS(klass);
  service->prompt_sync = noPrompt;
  service->prompt_async = noPromptAsync;
  service->prompt_finish = noPromptFinish;
}
void mine_no_prompt_service_init(MineNoPromptService *) {}
struct Deadline {
  GCancellable *cancel = g_cancellable_new();
  std::mutex mutex;
  std::condition_variable cv;
  bool done = false;
  std::thread timer;
  explicit Deadline(std::chrono::steady_clock::time_point expires)
      : timer([this, expires] {
          std::unique_lock guard(mutex);
          if (!cv.wait_until(guard, expires, [this] { return done; }))
            g_cancellable_cancel(cancel);
        }) {}
  ~Deadline() {
    {
      std::lock_guard guard(mutex);
      done = true;
    }
    cv.notify_all();
    timer.join();
    g_object_unref(cancel);
  }
};
struct FileLock {
  int fd = -1;
  std::string directory;
  const char *prefix;
  FileLock(std::chrono::steady_clock::time_point expires, bool dataProtection)
      : prefix(dataProtection ? "data-protection-" : "") {
    directory = std::string(g_get_user_state_dir()) + "/mine/security";
    if (g_mkdir_with_parents(directory.c_str(), 0700) < 0)
      fail(MINE_SECRET_UNAVAILABLE);
    struct stat st{};
    if (::lstat(directory.c_str(), &st) || !S_ISDIR(st.st_mode) ||
        st.st_uid != ::geteuid() || (st.st_mode & 077))
      fail(MINE_SECRET_UNAVAILABLE);
    fd = ::open(path("secret-service.lock").c_str(),
                O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0)
      fail(MINE_SECRET_UNAVAILABLE);
    while (::flock(fd, LOCK_EX | LOCK_NB) < 0) {
      if (errno != EWOULDBLOCK && errno != EAGAIN) {
        ::close(fd);
        fd = -1;
        fail(MINE_SECRET_UNAVAILABLE);
      }
      if (std::chrono::steady_clock::now() >= expires) {
        ::close(fd);
        fd = -1;
        fail(MINE_SECRET_UNAVAILABLE);
      }
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
  }
  std::string path(const char *name) const {
    return directory + "/" + prefix + name;
  }
  ~FileLock() {
    if (fd >= 0) {
      ::flock(fd, LOCK_UN);
      ::close(fd);
    }
  }
};
struct CollectionRecord {
  std::string path, label;
};
bool loadRecord(const std::string &name, CollectionRecord &record) {
  int fd = ::open(name.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
  if (fd < 0) {
    if (errno == ENOENT)
      return false;
    fail(MINE_SECRET_UNAVAILABLE);
  }
  struct stat st{};
  bool valid = ::fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_uid == ::geteuid() &&
               !(st.st_mode & 077) && st.st_size > 0 && st.st_size <= 4096;
  if (!valid) {
    ::close(fd);
    fail(MINE_SECRET_UNAVAILABLE);
  }
  std::string contents(size_t(st.st_size), '\0');
  size_t at = 0;
  while (at < contents.size()) {
    ssize_t got = ::read(fd, contents.data() + at, contents.size() - at);
    if (got < 0 && errno == EINTR)
      continue;
    if (got <= 0) {
      ::close(fd);
      fail(MINE_SECRET_UNAVAILABLE);
    }
    at += size_t(got);
  }
  ::close(fd);
  const std::string prefix = "MineSecretCollection1\n";
  if (contents.compare(0, prefix.size(), prefix))
    fail(MINE_SECRET_UNAVAILABLE);
  size_t end = contents.find('\n', prefix.size());
  if (end == std::string::npos || contents.back() != '\n')
    fail(MINE_SECRET_UNAVAILABLE);
  record.path = contents.substr(prefix.size(), end - prefix.size());
  record.label = contents.substr(end + 1, contents.size() - end - 2);
  if (!g_variant_is_object_path(record.path.c_str()) ||
      record.label.compare(0, 14, "Mine Keychain ") ||
      !g_uuid_string_is_valid(record.label.c_str() + 14))
    fail(MINE_SECRET_UNAVAILABLE);
  return true;
}
Object<SecretCollection> ownedCollection(SecretService *service, const FileLock &lock,
                                         GCancellable *cancel, bool fixtureMode) {
  const char *fixture = fixtureMode ? g_getenv("MINE_SECRET_COLLECTION_PATH") : nullptr;
  Error error;
  CollectionRecord record;
  const bool overridePath = fixture && *fixture;
  const std::string filename = lock.path("collection.v1");
  if (overridePath) {
    if (g_strcmp0(g_getenv("MINE_SECRET_FIXTURE"), "1") || !g_variant_is_object_path(fixture))
      fail(MINE_SECRET_PARAM);
    record.path = fixture;
  }
  bool existed = overridePath || loadRecord(filename, record);
  Object<SecretCollection> collection;
  if (existed) {
    collection.reset(secret_collection_new_for_dbus_path_sync(
        service, record.path.c_str(), SECRET_COLLECTION_NONE, cancel, error.out()));
    if (!collection)
      fail(errorStatus(error.value));
    gchar *actual = secret_collection_get_label(collection.get());
    bool owned =
        actual && (overridePath ? g_str_has_prefix(actual, "Mine ") : record.label == actual);
    g_free(actual);
    if (!owned)
      fail(MINE_SECRET_UNAVAILABLE);
  } else {
    gchar *id = g_uuid_string_random();
    record.label = std::string("Mine Keychain ") + id;
    g_free(id);
    // alias=NULL never reads/changes the service's default alias. Prompt
    // handling is explicitly denied by the service subclass above.
    collection.reset(secret_collection_create_sync(service, record.label.c_str(), nullptr,
                                                   SECRET_COLLECTION_CREATE_NONE, cancel,
                                                   error.out()));
    if (!collection)
      fail(errorStatus(error.value));
    record.path = g_dbus_proxy_get_object_path(G_DBUS_PROXY(collection.get()));
    std::string contents = "MineSecretCollection1\n" + record.path + "\n" + record.label + "\n";
    if (!g_file_set_contents_full(filename.c_str(), contents.data(), contents.size(),
                                  static_cast<GFileSetContentsFlags>(
                                      G_FILE_SET_CONTENTS_CONSISTENT | G_FILE_SET_CONTENTS_DURABLE),
                                  0600, error.out())) {
      Error cleanup;
      secret_collection_delete_sync(collection.get(), cancel, cleanup.out());
      fail(MINE_SECRET_UNAVAILABLE);
    }
  }
  if (secret_collection_get_locked(collection.get()))
    fail(MINE_SECRET_LOCKED);
  return collection;
}
SecretSchema genericSchema = [] {
  SecretSchema value{};
  value.name = "org.mine.SecItem.GenericPassword.v1";
  value.flags = SECRET_SCHEMA_NONE;
  value.attributes[0] = {"account", SECRET_SCHEMA_ATTRIBUTE_STRING};
  value.attributes[1] = {"service", SECRET_SCHEMA_ATTRIBUTE_STRING};
  value.attributes[2] = {referenceAttribute, SECRET_SCHEMA_ATTRIBUTE_STRING};
  return value;
}();
SecretSchema protectedGenericSchema = [] {
  SecretSchema value = genericSchema;
  value.name = "org.mine.SecItem.ProtectedGenericPassword.v1";
  value.attributes[3] = {"owner", SECRET_SCHEMA_ATTRIBUTE_STRING};
  return value;
}();
SecretSchema internetSchema = [] {
  SecretSchema value{};
  value.name = "org.mine.SecItem.InternetPassword.v1";
  value.flags = SECRET_SCHEMA_NONE;
  value.attributes[0] = {"owner", SECRET_SCHEMA_ATTRIBUTE_STRING};
  for (size_t index = 0; index < std::size(internetIdentity); ++index) {
    const auto &attribute = internetIdentity[index];
    value.attributes[index + 1] = {
        attribute.name, attribute.key == MINE_SECRET_PORT ? SECRET_SCHEMA_ATTRIBUTE_INTEGER
                                                         : SECRET_SCHEMA_ATTRIBUTE_STRING};
  }
  value.attributes[1 + std::size(internetIdentity)] =
      {referenceAttribute, SECRET_SCHEMA_ATTRIBUTE_STRING};
  return value;
}();
std::string passwordOwner() {
  if (!mine::active_loader || mine::active_loader->executable.empty())
    fail(MINE_SECRET_UNAVAILABLE);
  const std::string path = mine::active_loader->executable.string();
  // Use the host-resolved executable path, which is immutable during guest execution.
  std::unique_ptr<gchar, decltype(&g_free)> digest(
      g_compute_checksum_for_data(G_CHECKSUM_SHA256,
                                  reinterpret_cast<const guchar *>(path.data()), path.size()),
      g_free);
  if (!digest)
    fail(MINE_SECRET_ALLOCATE);
  return digest.get();
}
using AttributeTable = std::unique_ptr<GHashTable, decltype(&g_hash_table_unref)>;
const char *attribute(GHashTable *table, const char *name) {
  return static_cast<const char *>(g_hash_table_lookup(table, name));
}
struct Attributes {
  GHashTable *value = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free);
  ~Attributes() { g_hash_table_unref(value); }
  void set(const char *key, const std::string &value_) {
    g_hash_table_insert(value, g_strdup(key), g_strdup(value_.c_str()));
  }
};
using Identity = std::map<std::string, std::string>;

Identity replacementIdentity(const Request &request, bool internet) {
  Identity changed;
  auto collect = [&](const auto &identity) {
    for (const auto &entry : identity) {
      auto field = request.fields.find(entry.replacement);
      if (field != request.fields.end())
        changed.emplace(entry.name, entry.key == MINE_SECRET_PORT
                                        ? std::to_string(port(field->second))
                                        : text(field->second));
    }
  };
  if (internet)
    collect(internetIdentity);
  else
    collect(genericIdentity);
  return changed;
}
template <size_t N>
void setIdentity(Attributes &attributes, const Request &request,
                 const IdentityAttribute (&identity)[N]) {
  for (const auto &attribute : identity) {
    auto field = request.fields.find(attribute.key);
    if (field == request.fields.end()) {
      if (request.op == MINE_SECRET_ADD)
        attributes.set(attribute.name, attribute.defaultValue);
      continue;
    }
    attributes.set(attribute.name, attribute.key == MINE_SECRET_PORT
                                       ? std::to_string(port(field->second))
                                       : text(field->second));
  }
}
struct Payload {
  bool hasGeneric = false;
  Bytes generic, data;
};
void updatePayload(Payload &payload, const Request &request) {
  if (auto field = request.fields.find(MINE_SECRET_GENERIC); field != request.fields.end()) {
    payload.hasGeneric = true;
    payload.generic = field->second.data;
  }
  if (auto field = request.fields.find(MINE_SECRET_DATA); field != request.fields.end())
    payload.data = field->second.data;
}
Bytes encodePayload(const Payload &v) {
  Bytes b;
  put32(b, payloadMagic);
  put32(b, v.hasGeneric ? 1 : 0);
  put64(b, v.generic.size());
  put64(b, v.data.size());
  b.insert(b.end(), v.generic.begin(), v.generic.end());
  b.insert(b.end(), v.data.begin(), v.data.end());
  return b;
}
struct ValueFree {
  void operator()(SecretValue *p) const {
    if (p)
      secret_value_unref(p);
  }
};
using Value = std::unique_ptr<SecretValue, ValueFree>;
Payload payload(SecretItem *item, GCancellable *cancel) {
  Error error;
  if (!secret_item_load_secret_sync(item, cancel, error.out()))
    fail(errorStatus(error.value));
  Value v(secret_item_get_secret(item));
  if (!v)
    fail(MINE_SECRET_LOCKED);
  gsize n = 0;
  const auto *p = reinterpret_cast<const uint8_t *>(secret_value_get(v.get(), &n));
  if (!p || n < 24 || read32(p) != payloadMagic || read32(p + 4) > 1)
    fail(MINE_SECRET_DECODE);
  uint64_t ng = read64(p + 8), nd = read64(p + 16);
  if (ng > n - 24 || nd != n - 24 - ng)
    fail(MINE_SECRET_DECODE);
  Payload result{read32(p + 4) != 0, Bytes(p + 24, p + 24 + ng), Bytes(p + 24 + ng, p + n)};
  if (!result.hasGeneric && ng)
    fail(MINE_SECRET_DECODE);
  return result;
}
template <size_t N>
void appendIdentity(Bytes &fields, GHashTable *attributes, const IdentityAttribute (&identity)[N]) {
  for (const auto &entry : identity) {
    const char *value = attribute(attributes, entry.name);
    if (!value)
      fail(MINE_SECRET_DECODE);
    if (entry.key == MINE_SECRET_PORT) {
      char *end = nullptr;
      unsigned long number = std::strtoul(value, &end, 10);
      if (!*value || *end || number > UINT16_MAX)
        fail(MINE_SECRET_DECODE);
      putField(fields, entry.key, MINE_SECRET_UINT16, Bytes{uint8_t(number), uint8_t(number >> 8)});
    } else {
      putField(fields, entry.key, MINE_SECRET_UTF8, bytes(value));
    }
  }
}
std::string serviceReference(SecretItem *item, const SecretSchema *schema, GCancellable *cancel) {
  AttributeTable attrs(secret_item_get_attributes(item), g_hash_table_unref);
  if (!attrs) fail(MINE_SECRET_DECODE);
  if (const char *id = attribute(attrs.get(), referenceAttribute)) return id;
  // Older items have no identity until first returned as an item reference.
  auto id = newReference();
  g_hash_table_insert(attrs.get(), g_strdup(referenceAttribute), g_strdup(id.c_str()));
  Error error;
  if (!secret_item_set_attributes_sync(item, schema, attrs.get(), cancel, error.out()))
    fail(errorStatus(error.value));
  return id;
}
void appendResult(Bytes &out, SecretItem *item, const Payload &v, uint32_t flags,
                  const SecretSchema *schema, GCancellable *cancel) {
  Bytes record;
  uint32_t count = 0;
  Bytes fields;
  if (flags & MINE_SECRET_RETURN_ATTRIBUTES) {
    AttributeTable attributes(secret_item_get_attributes(item), g_hash_table_unref);
    if (!attributes)
      fail(MINE_SECRET_DECODE);
    if (flags & MINE_SECRET_CLASS_INTERNET) {
      appendIdentity(fields, attributes.get(), internetIdentity);
      count += std::size(internetIdentity);
    } else {
      appendIdentity(fields, attributes.get(), genericIdentity);
      count += std::size(genericIdentity);
    }
    putField(fields, MINE_SECRET_ACCESSIBLE, MINE_SECRET_UTF8, bytes("ak"));
    putField(fields, MINE_SECRET_SYNCHRONIZABLE, MINE_SECRET_BOOLEAN, Bytes{0});
    count += 2;
    std::unique_ptr<gchar, decltype(&g_free)> label(secret_item_get_label(item), g_free);
    if (label) {
      putField(fields, MINE_SECRET_LABEL, MINE_SECRET_UTF8, bytes(label.get()));
      ++count;
    }
    if (v.hasGeneric) {
      putField(fields, MINE_SECRET_GENERIC, MINE_SECRET_BYTES, v.generic);
      count++;
    }
  }
  if (flags & MINE_SECRET_RETURN_DATA) {
    putField(fields, MINE_SECRET_DATA, MINE_SECRET_BYTES, v.data);
    count++;
  }
  if (flags & referenceReturns) {
    appendReference(fields, serviceReference(item, schema, cancel), flags);
    ++count;
  }
  put32(record, count);
  record.insert(record.end(), fields.begin(), fields.end());
  put64(out, record.size());
  out.insert(out.end(), record.begin(), record.end());
}

Value secretValue(const Payload &payload) {
  auto encoded = encodePayload(payload);
  return Value(secret_value_new(reinterpret_cast<const char *>(encoded.data()), encoded.size(),
                                "application/vnd.mine.secitem-v1"));
}

void updateServiceItems(SecretCollection *collection, const SecretSchema *schema,
                        const std::vector<std::pair<SecretItem *, Payload>> &selected,
                        const Request &request, GCancellable *cancel) {
  const bool internet = (request.flags & MINE_SECRET_CLASS_INTERNET) != 0;
  const auto replacements = replacementIdentity(request, internet);
  const auto label = request.fields.find(MINE_SECRET_LABEL);
  const bool updateSecret = request.fields.count(MINE_SECRET_GENERIC) ||
                            request.fields.count(MINE_SECRET_DATA);
  const std::string newLabel = label == request.fields.end() ? std::string{} : text(label->second);
  struct Change {
    SecretItem *item;
    AttributeTable attributes{nullptr, g_hash_table_unref};
    AttributeTable newAttributes{nullptr, g_hash_table_unref};
    std::unique_ptr<gchar, decltype(&g_free)> label{nullptr, g_free};
    Value secret, newSecret;
    bool attributesAttempted = false, labelAttempted = false, secretAttempted = false;

    explicit Change(SecretItem *value) : item(value) {}
  };
  std::vector<Change> changes;
  changes.reserve(selected.size());
  std::set<Identity> destinations;
  for (const auto &[item, payload] : selected) {
    auto &change = changes.emplace_back(item);
    if (label != request.fields.end())
      change.label.reset(secret_item_get_label(item));
    if (updateSecret) {
      auto updated = payload;
      updatePayload(updated, request);
      change.secret = secretValue(payload);
      change.newSecret = secretValue(updated);
    }
    if (replacements.empty())
      continue;

    change.attributes.reset(secret_item_get_attributes(item));
    if (!change.attributes)
      fail(MINE_SECRET_DECODE);
    Attributes target;
    Identity identity;
    auto collect = [&](const auto &keys) {
      for (const auto &entry : keys) {
        auto replacement = replacements.find(entry.name);
        const char *current = attribute(change.attributes.get(), entry.name);
        if (!current)
          fail(MINE_SECRET_DECODE);
        identity.emplace(entry.name, replacement == replacements.end() ? current : replacement->second);
      }
    };
    if (ownerScoped(request.flags)) {
      const char *owner = attribute(change.attributes.get(), "owner");
      if (!owner)
        fail(MINE_SECRET_DECODE);
      identity.emplace("owner", owner);
    }
    if (internet) collect(internetIdentity);
    else collect(genericIdentity);
    if (!destinations.insert(identity).second)
      fail(MINE_SECRET_DUPLICATE);
    for (const auto &[key, value] : identity)
      target.set(key.c_str(), value);
    Error error;
    GList *raw = secret_collection_search_sync(collection, schema, target.value, SECRET_SEARCH_ALL,
                                               cancel, error.out());
    std::unique_ptr<GList, void (*)(GList *)> conflicts(
        raw, [](GList *list) { g_list_free_full(list, g_object_unref); });
    if (error.value)
      fail(errorStatus(error.value));
    const char *path = g_dbus_proxy_get_object_path(G_DBUS_PROXY(item));
    for (auto *match = raw; match; match = match->next)
      if (std::strcmp(path, g_dbus_proxy_get_object_path(G_DBUS_PROXY(match->data))))
        fail(MINE_SECRET_DUPLICATE);
    if (const char *id = attribute(change.attributes.get(), referenceAttribute))
      target.set(referenceAttribute, id);
    change.newAttributes.reset(g_hash_table_ref(target.value));
  }

  try {
    for (auto &change : changes) {
      Error error;
      if (change.newAttributes) {
        change.attributesAttempted = true;
        if (!secret_item_set_attributes_sync(change.item, schema, change.newAttributes.get(),
                                             cancel, error.out()))
          fail(errorStatus(error.value));
      }
      if (change.label) {
        change.labelAttempted = true;
        if (!secret_item_set_label_sync(change.item, newLabel.c_str(), cancel, error.out()))
          fail(errorStatus(error.value));
      }
      if (change.newSecret) {
        change.secretAttempted = true;
        if (!secret_item_set_secret_sync(change.item, change.newSecret.get(), cancel, error.out()))
          fail(errorStatus(error.value));
      }
    }
  } catch (const Failure &) {
    // Secret Service writes individual properties. Restore attempted writes in
    // reverse order with a fresh deadline so a timed-out commit can recover.
    Deadline rollback(std::chrono::steady_clock::now() + operationTimeout);
    for (auto it = changes.rbegin(); it != changes.rend(); ++it) {
      if (it->secretAttempted)
        secret_item_set_secret_sync(it->item, it->secret.get(), rollback.cancel, nullptr);
      if (it->labelAttempted)
        secret_item_set_label_sync(it->item, it->label.get(), rollback.cancel, nullptr);
      if (it->attributesAttempted)
        secret_item_set_attributes_sync(it->item, nullptr, it->attributes.get(), rollback.cancel,
                                        nullptr);
    }
    throw;
  }
}
constexpr uint32_t localStoreMagic = 0x4d4b4631;
constexpr uint32_t sealedStoreMagic = 0x4d4b4632;
constexpr uint32_t localRecordInternet = 1, localRecordHasReference = 2;
constexpr size_t maxLocalStoreBytes = 32 * 1024 * 1024;
constexpr size_t nonceBytes = 12, tagBytes = 16, sealedHeaderBytes = 4 + nonceBytes + tagBytes;
struct LocalRecord {
  bool internet = false;
  std::string owner;
  std::string label;
  std::string reference;
  Identity attrs;
  Payload payload;
};
bool readAllFd(int fd, Bytes &out, size_t limit) {
  struct stat st{};
  if (::fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_uid != ::geteuid() ||
      (st.st_mode & 077) || st.st_size < 0 || uint64_t(st.st_size) > limit)
    return false;
  out.resize(size_t(st.st_size));
  size_t at = 0;
  while (at < out.size()) {
    ssize_t got = ::read(fd, out.data() + at, out.size() - at);
    if (got < 0 && errno == EINTR) continue;
    if (got <= 0) return false;
    at += size_t(got);
  }
  return true;
}
bool readPrivateFile(const std::string &path, Bytes &out, size_t limit) {
  int fd = ::open(path.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
  if (fd < 0) {
    if (errno == ENOENT) return false;
    fail(MINE_SECRET_UNAVAILABLE);
  }
  const bool ok = readAllFd(fd, out, limit);
  ::close(fd);
  if (!ok) fail(MINE_SECRET_UNAVAILABLE);
  return true;
}
void savePrivateFile(const std::string &path, const Bytes &data) {
  Error error;
  if (!g_file_set_contents_full(
          path.c_str(), reinterpret_cast<const gchar *>(data.data()), data.size(),
          static_cast<GFileSetContentsFlags>(G_FILE_SET_CONTENTS_CONSISTENT |
                                             G_FILE_SET_CONTENTS_DURABLE),
          0600, error.out()))
    fail(MINE_SECRET_UNAVAILABLE);
}
void secureRandom(uint8_t *out, size_t size) {
  while (size) {
    const ssize_t got = ::getrandom(out, size, 0);
    if (got < 0 && errno == EINTR) continue;
    if (got <= 0) fail(MINE_SECRET_UNAVAILABLE);
    out += got;
    size -= size_t(got);
  }
}
struct LocalStoreCipher {
  mbedtls_gcm_context context;
  LocalStoreCipher() { mbedtls_gcm_init(&context); }
  ~LocalStoreCipher() { mbedtls_gcm_free(&context); }

  void setKey(const std::string &path, bool create) {
    struct Key {
      Bytes bytes;
      ~Key() {
        if (!bytes.empty()) mbedtls_platform_zeroize(bytes.data(), bytes.size());
      }
    } key;
    constexpr size_t keyBytes = 32;
    if (!readPrivateFile(path, key.bytes, keyBytes)) {
      if (!create) fail(MINE_SECRET_UNAVAILABLE);
      key.bytes.resize(keyBytes);
      secureRandom(key.bytes.data(), key.bytes.size());
      savePrivateFile(path, key.bytes);
    }
    if (key.bytes.size() != keyBytes ||
        mbedtls_gcm_setkey(&context, MBEDTLS_CIPHER_ID_AES, key.bytes.data(), keyBytes * 8))
      fail(MINE_SECRET_UNAVAILABLE);
  }
};
void putString(Bytes &b, const std::string &s) {
  put32(b, uint32_t(s.size()));
  b.insert(b.end(), s.begin(), s.end());
}
bool getString(const uint8_t *&p, size_t &rem, std::string &out) {
  if (rem < 4) return false;
  uint32_t len = read32(p);
  p += 4;
  rem -= 4;
  if (len > rem) return false;
  out.assign(reinterpret_cast<const char *>(p), len);
  p += len;
  rem -= len;
  return true;
}
std::vector<LocalRecord> loadLocalStore(const std::string &path, const std::string &keyPath,
                                        bool &legacy) {
  std::vector<LocalRecord> items;
  Bytes raw;
  if (!readPrivateFile(path, raw, maxLocalStoreBytes + sealedHeaderBytes))
    return items;
  if (raw.size() >= sealedHeaderBytes && read32(raw.data()) == sealedStoreMagic) {
    LocalStoreCipher cipher;
    cipher.setKey(keyPath, false);
    Bytes plain(raw.size() - sealedHeaderBytes);
    const auto *nonce = raw.data() + 4;
    const auto *tag = nonce + nonceBytes;
    if (mbedtls_gcm_auth_decrypt(&cipher.context, plain.size(), nonce, nonceBytes,
                                 raw.data(), 4, tag, tagBytes, raw.data() + sealedHeaderBytes,
                                 plain.data()))
      fail(MINE_SECRET_DECODE);
    raw = std::move(plain);
  } else {
    legacy = true;
    if (raw.empty()) return items;
  }
  if (raw.size() < 8 || raw.size() > maxLocalStoreBytes || read32(raw.data()) != localStoreMagic)
    fail(MINE_SECRET_DECODE);
  uint32_t count = read32(raw.data() + 4);
  const uint8_t *p = raw.data() + 8;
  size_t rem = raw.size() - 8;
  // Two record words, two string lengths and one payload header per item.
  if (count > rem / 40) fail(MINE_SECRET_DECODE);
  items.reserve(count);
  for (uint32_t i = 0; i < count; ++i) {
    if (rem < 8) fail(MINE_SECRET_DECODE);
    LocalRecord rec;
    const uint32_t flags = read32(p);
    if (flags & ~(localRecordInternet | localRecordHasReference)) fail(MINE_SECRET_DECODE);
    rec.internet = (flags & localRecordInternet) != 0;
    uint32_t attrCount = read32(p + 4);
    p += 8;
    rem -= 8;
    if (!getString(p, rem, rec.owner) || !getString(p, rem, rec.label))
      fail(MINE_SECRET_DECODE);
    if ((flags & localRecordHasReference) &&
        (!getString(p, rem, rec.reference) || rec.reference.size() != 2 * MINE_SECRET_REF_ID_SIZE))
      fail(MINE_SECRET_DECODE);
    for (uint32_t a = 0; a < attrCount; ++a) {
      std::string k, v;
      if (!getString(p, rem, k) || !getString(p, rem, v))
        fail(MINE_SECRET_DECODE);
      rec.attrs.emplace(std::move(k), std::move(v));
    }
    if (rem < 24 || read32(p) != payloadMagic || read32(p + 4) > 1)
      fail(MINE_SECRET_DECODE);
    rec.payload.hasGeneric = read32(p + 4) != 0;
    uint64_t ng = read64(p + 8), nd = read64(p + 16);
    p += 24;
    rem -= 24;
    if (ng > rem || nd > rem - ng) fail(MINE_SECRET_DECODE);
    rec.payload.generic.assign(p, p + ng);
    p += ng;
    rem -= ng;
    rec.payload.data.assign(p, p + nd);
    p += nd;
    rem -= nd;
    items.push_back(std::move(rec));
  }
  if (rem != 0) fail(MINE_SECRET_DECODE);
  return items;
}
void saveLocalStore(const std::string &path, const std::string &keyPath,
                    const std::vector<LocalRecord> &items) {
  Bytes out;
  put32(out, localStoreMagic);
  put32(out, uint32_t(items.size()));
  for (const auto &rec : items) {
    put32(out, (rec.internet ? localRecordInternet : 0) |
               (rec.reference.empty() ? 0 : localRecordHasReference));
    put32(out, uint32_t(rec.attrs.size()));
    putString(out, rec.owner);
    putString(out, rec.label);
    if (!rec.reference.empty()) putString(out, rec.reference);
    for (const auto &[k, v] : rec.attrs) {
      putString(out, k);
      putString(out, v);
    }
    Bytes enc = encodePayload(rec.payload);
    out.insert(out.end(), enc.begin(), enc.end());
    if (out.size() > maxLocalStoreBytes) fail(MINE_SECRET_UNAVAILABLE);
  }
  LocalStoreCipher cipher;
  cipher.setKey(keyPath, true);
  Bytes sealed;
  put32(sealed, sealedStoreMagic);
  sealed.resize(sealedHeaderBytes + out.size());
  auto *nonce = sealed.data() + 4;
  auto *tag = nonce + nonceBytes;
  secureRandom(nonce, nonceBytes);
  if (mbedtls_gcm_crypt_and_tag(&cipher.context, MBEDTLS_GCM_ENCRYPT, out.size(),
                                nonce, nonceBytes, sealed.data(), 4, out.data(),
                                sealed.data() + sealedHeaderBytes, tagBytes, tag))
    fail(MINE_SECRET_UNAVAILABLE);
  savePrivateFile(path, sealed);
}
void appendLocalResult(Bytes &out, const LocalRecord &rec, uint32_t flags) {
  Bytes record;
  uint32_t count = 0;
  Bytes fields;
  if (flags & MINE_SECRET_RETURN_ATTRIBUTES) {
    auto emitAttr = [&](const IdentityAttribute &entry) {
      auto it = rec.attrs.find(entry.name);
      const std::string &val = it != rec.attrs.end() ? it->second : std::string(entry.defaultValue);
      if (entry.key == MINE_SECRET_PORT) {
        unsigned long number = std::strtoul(val.c_str(), nullptr, 10);
        putField(fields, entry.key, MINE_SECRET_UINT16, Bytes{uint8_t(number), uint8_t(number >> 8)});
      } else {
        putField(fields, entry.key, MINE_SECRET_UTF8, bytes(val));
      }
      ++count;
    };
    if (flags & MINE_SECRET_CLASS_INTERNET) {
      for (const auto &entry : internetIdentity) emitAttr(entry);
    } else {
      for (const auto &entry : genericIdentity) emitAttr(entry);
    }
    putField(fields, MINE_SECRET_ACCESSIBLE, MINE_SECRET_UTF8, bytes("ak"));
    putField(fields, MINE_SECRET_SYNCHRONIZABLE, MINE_SECRET_BOOLEAN, Bytes{0});
    count += 2;
    if (!rec.label.empty()) {
      putField(fields, MINE_SECRET_LABEL, MINE_SECRET_UTF8, bytes(rec.label));
      ++count;
    }
    if (rec.payload.hasGeneric) {
      putField(fields, MINE_SECRET_GENERIC, MINE_SECRET_BYTES, rec.payload.generic);
      ++count;
    }
  }
  if (flags & MINE_SECRET_RETURN_DATA) {
    putField(fields, MINE_SECRET_DATA, MINE_SECRET_BYTES, rec.payload.data);
    ++count;
  }
  if (flags & referenceReturns) {
    appendReference(fields, rec.reference, flags);
    ++count;
  }
  put32(record, count);
  record.insert(record.end(), fields.begin(), fields.end());
  put64(out, record.size());
  out.insert(out.end(), record.begin(), record.end());
}
Bytes executeLocalFallback(const Request &r, const std::string &appOwner, const FileLock &lock) {
  const std::string storePath = lock.path("keychain.v1");
  const std::string keyPath = lock.path("keychain.key");
  bool legacy = false;
  std::vector<LocalRecord> items = loadLocalStore(storePath, keyPath, legacy);
  const bool internet = (r.flags & MINE_SECRET_CLASS_INTERNET) != 0;
  Identity queryAttrs;
  auto collect = [&](const auto &identity) {
    for (const auto &entry : identity) {
      auto field = r.fields.find(entry.key);
      if (field == r.fields.end()) {
        if (r.op == MINE_SECRET_ADD)
          queryAttrs.emplace(entry.name, entry.defaultValue);
        continue;
      }
      queryAttrs.emplace(entry.name, entry.key == MINE_SECRET_PORT
                                         ? std::to_string(port(field->second))
                                         : text(field->second));
    }
  };
  if (internet) collect(internetIdentity);
  else collect(genericIdentity);

  std::vector<size_t> matched;
  for (size_t i = 0; i < items.size(); ++i) {
    const auto &rec = items[i];
    if (rec.internet != internet) continue;
    if (rec.owner != appOwner) continue;
    if (!r.references.empty() && !r.references.contains(rec.reference)) continue;
    bool ok = true;
    for (const auto &[k, v] : queryAttrs) {
      auto it = rec.attrs.find(k);
      if (it == rec.attrs.end() || it->second != v) { ok = false; break; }
    }
    if (!ok) continue;
    auto label = r.fields.find(r.op == MINE_SECRET_UPDATE ? MINE_SECRET_MATCH_LABEL : MINE_SECRET_LABEL);
    if (r.op != MINE_SECRET_ADD && label != r.fields.end()) {
      if (rec.label != text(label->second)) continue;
    }
    auto generic = r.fields.find(r.op == MINE_SECRET_UPDATE ? MINE_SECRET_MATCH_GENERIC : MINE_SECRET_GENERIC);
    if ((r.op == MINE_SECRET_COPY || r.op == MINE_SECRET_DELETE || r.op == MINE_SECRET_UPDATE) &&
        generic != r.fields.end() &&
        (!rec.payload.hasGeneric || generic->second.data != rec.payload.generic))
      continue;
    matched.push_back(i);
  }

  Bytes response;
  put32(response, resultMagic);
  put32(response, 0);
  uint32_t count = 0;
  bool dirty = legacy;
  if (r.op == MINE_SECRET_ADD) {
    if (!matched.empty()) fail(MINE_SECRET_DUPLICATE);
    LocalRecord rec;
    rec.internet = internet;
    rec.owner = appOwner;
    rec.reference = newReference();
    rec.attrs = std::move(queryAttrs);
    rec.label = r.fields.count(MINE_SECRET_LABEL)
                    ? text(r.fields.at(MINE_SECRET_LABEL))
                    : (internet ? "Mine internet password" : "Mine generic password");
    if (auto f = r.fields.find(MINE_SECRET_GENERIC); f != r.fields.end()) {
      rec.payload.hasGeneric = true;
      rec.payload.generic = f->second.data;
    }
    if (auto f = r.fields.find(MINE_SECRET_DATA); f != r.fields.end())
      rec.payload.data = f->second.data;
    items.push_back(std::move(rec));
    dirty = true;
    if (r.flags & MINE_SECRET_RETURN_MASK) {
      appendLocalResult(response, items.back(), r.flags);
      count = 1;
    }
  } else {
    if (matched.empty()) fail(MINE_SECRET_NOT_FOUND);
    if (r.op == MINE_SECRET_DELETE) {
      for (auto it = matched.rbegin(); it != matched.rend(); ++it)
        items.erase(items.begin() + ptrdiff_t(*it));
      dirty = true;
    } else if (r.op == MINE_SECRET_UPDATE) {
      const Identity replacements = replacementIdentity(r, internet);
      for (size_t idx : matched) {
        auto &rec = items[idx];
        for (const auto &[key, value] : replacements)
          rec.attrs.insert_or_assign(key, value);
        if (auto f = r.fields.find(MINE_SECRET_LABEL); f != r.fields.end())
          rec.label = text(f->second);
        updatePayload(rec.payload, r);
      }
      if (!replacements.empty()) {
        std::set<const Identity *, decltype([](auto *a, auto *b) { return *a < *b; })> identities;
        for (const auto &rec : items) {
          if (rec.internet == internet && rec.owner == appOwner &&
              !identities.insert(&rec.attrs).second)
            fail(MINE_SECRET_DUPLICATE);
        }
      }
      dirty = true;
    } else if (r.flags & MINE_SECRET_RETURN_MASK) {
      for (size_t idx : matched) {
        auto &rec = items[idx];
        if ((r.flags & referenceReturns) && rec.reference.empty()) {
          rec.reference = newReference();
          dirty = true;
        }
        appendLocalResult(response, rec, r.flags);
        ++count;
        if (!(r.flags & MINE_SECRET_MATCH_ALL)) break;
      }
    }
  }
  if (dirty) saveLocalStore(storePath, keyPath, items);
  for (unsigned i = 0; i < 4; i++)
    response[4 + i] = uint8_t(count >> (i * 8));
  if (!count) return {};
  return response;
}
Bytes execute(const Request &r, const std::string &appOwner) {
  const bool dataProtection = (r.flags & MINE_SECRET_DATA_PROTECTION) != 0;
  const char *fixturePath = g_getenv("MINE_SECRET_COLLECTION_PATH");
  const bool fixtureMode = !dataProtection &&
      (g_strcmp0(g_getenv("MINE_SECRET_FIXTURE"), "1") == 0 || (fixturePath && *fixturePath));
  const auto expires = std::chrono::steady_clock::now() + operationTimeout;
  FileLock lock(expires, dataProtection);
  auto exists = [&lock](const char *name) {
    struct stat status{};
    if (::lstat(lock.path(name).c_str(), &status) == 0) return true;
    if (errno != ENOENT) fail(MINE_SECRET_UNAVAILABLE);
    return false;
  };
  const bool hasCollection = fixtureMode || exists("collection.v1");
  const bool hasLocalStore = !fixtureMode && exists("keychain.v1");
  // Keep a headless profile on its established backend if Secret Service
  // becomes available later. Otherwise a successful add could vanish on lookup.
  if (hasLocalStore && !hasCollection)
    return executeLocalFallback(r, appOwner, lock);
  const bool canFallback = !fixtureMode && (!hasCollection || hasLocalStore);
  Deadline deadline(expires);
  Error error;
  Object<SecretService> service(
      secret_service_open_sync(mine_no_prompt_service_get_type(), "org.freedesktop.secrets",
                               SECRET_SERVICE_NONE, deadline.cancel, error.out()));
  if (!service) {
    if (canFallback)
      return executeLocalFallback(r, appOwner, lock);
    fail(errorStatus(error.value));
  }
  gchar *owner = g_dbus_proxy_get_name_owner(G_DBUS_PROXY(service.get()));
  if (!owner) {
    if (canFallback)
      return executeLocalFallback(r, appOwner, lock);
    fail(MINE_SECRET_UNAVAILABLE);
  }
  g_free(owner);
  Object<SecretCollection> collection;
  try {
    collection = ownedCollection(service.get(), lock, deadline.cancel, fixtureMode);
  } catch (Failure e) {
    if (canFallback && (e.status == MINE_SECRET_UNAVAILABLE || e.status == MINE_SECRET_LOCKED))
      return executeLocalFallback(r, appOwner, lock);
    throw;
  }
  Attributes attributes;
  const bool internet = (r.flags & MINE_SECRET_CLASS_INTERNET) != 0;
  const SecretSchema *schema = internet ? &internetSchema :
                               dataProtection ? &protectedGenericSchema : &genericSchema;
  if (ownerScoped(r.flags))
    attributes.set("owner", appOwner);
  if (internet) setIdentity(attributes, r, internetIdentity);
  else setIdentity(attributes, r, genericIdentity);
  using SearchResults = std::unique_ptr<GList, void (*)(GList *)>;
  std::vector<SearchResults> matches;
  auto search = [&] {
    SearchResults result(secret_collection_search_sync(collection.get(), schema, attributes.value,
                                                       SECRET_SEARCH_ALL, deadline.cancel, error.out()),
                         [](GList *list) { g_list_free_full(list, g_object_unref); });
    if (error.value) fail(errorStatus(error.value));
    if (result) matches.push_back(std::move(result));
  };
  if (r.references.empty()) {
    search();
  } else {
    for (const auto &id : r.references) {
      attributes.set(referenceAttribute, id);
      search();
    }
  }
  std::vector<std::pair<SecretItem *, Payload>> selected;
  const auto label = r.fields.find(r.op == MINE_SECRET_UPDATE ? MINE_SECRET_MATCH_LABEL : MINE_SECRET_LABEL);
  const auto generic = r.fields.find(r.op == MINE_SECRET_UPDATE ? MINE_SECRET_MATCH_GENERIC : MINE_SECRET_GENERIC);
  const bool referenceOnly = r.op == MINE_SECRET_COPY && (r.flags & referenceReturns) &&
      !(r.flags & (MINE_SECRET_RETURN_ATTRIBUTES | MINE_SECRET_RETURN_DATA)) &&
      generic == r.fields.end();
  for (const auto &result : matches) {
    for (GList *entry = result.get(); entry; entry = entry->next) {
      auto *item = SECRET_ITEM(entry->data);
      if (r.op != MINE_SECRET_ADD && label != r.fields.end()) {
        std::unique_ptr<gchar, decltype(&g_free)> actual(secret_item_get_label(item), g_free);
        if (!actual || text(label->second) != actual.get()) continue;
      }
      if (ownerScoped(r.flags)) {
        AttributeTable itemAttributes(secret_item_get_attributes(item), g_hash_table_unref);
        const char *itemOwner = itemAttributes ? attribute(itemAttributes.get(), "owner") : nullptr;
        if (!itemOwner || appOwner != itemOwner) continue;
      }
      if (secret_item_get_locked(item)) fail(MINE_SECRET_LOCKED);
      Payload current = referenceOnly ? Payload{} : payload(item, deadline.cancel);
      if (r.op != MINE_SECRET_ADD && generic != r.fields.end() &&
          (!current.hasGeneric || generic->second.data != current.generic))
        continue;
      selected.emplace_back(item, std::move(current));
    }
  }
  Bytes response;
  put32(response, resultMagic);
  put32(response, 0);
  uint32_t count = 0;
  if (r.op == MINE_SECRET_ADD) {
    if (!selected.empty())
      fail(MINE_SECRET_DUPLICATE);
    Payload v;
    if (auto f = r.fields.find(MINE_SECRET_GENERIC); f != r.fields.end()) {
      v.hasGeneric = true;
      v.generic = f->second.data;
    }
    if (auto f = r.fields.find(MINE_SECRET_DATA); f != r.fields.end())
      v.data = f->second.data;
    Value value = secretValue(v);
    attributes.set(referenceAttribute, newReference());
    Object<SecretItem> item(secret_item_create_sync(
        collection.get(), schema, attributes.value,
        r.fields.count(MINE_SECRET_LABEL) ? text(r.fields.at(MINE_SECRET_LABEL)).c_str() :
            internet ? "Mine internet password" : "Mine generic password", value.get(),
        SECRET_ITEM_CREATE_NONE, deadline.cancel, error.out()));
    if (!item)
      fail(errorStatus(error.value));
    if (r.flags & MINE_SECRET_RETURN_MASK) {
      appendResult(response, item.get(), v, r.flags, schema, deadline.cancel);
      count = 1;
    }
  } else {
    if (selected.empty())
      fail(MINE_SECRET_NOT_FOUND);
    if (r.op == MINE_SECRET_UPDATE) {
      updateServiceItems(collection.get(), schema, selected, r, deadline.cancel);
    } else if (r.op == MINE_SECRET_DELETE) {
      for (const auto &[item, current] : selected)
        if (!secret_item_delete_sync(item, deadline.cancel, error.out()))
          fail(errorStatus(error.value));
    } else if (r.flags & MINE_SECRET_RETURN_MASK) {
      for (const auto &[item, current] : selected) {
        appendResult(response, item, current, r.flags, schema, deadline.cancel);
        count++;
        if (!(r.flags & MINE_SECRET_MATCH_ALL))
          break;
      }
    }
  }
  for (unsigned i = 0; i < 4; i++)
    response[4 + i] = uint8_t(count >> (i * 8));
  if (!count)
    return {};
  return response;
}
std::mutex leaseMutex;
uint64_t nextLease = 1;
std::unordered_map<uint64_t, Bytes> leases;
} // namespace

extern "C" int32_t mine_host_secret_request(const uint8_t *request, uint64_t length,
                                            uint64_t *lease, uint64_t *size) {
  if (lease)
    *lease = 0;
  if (size)
    *size = 0;
  if (!lease || !size)
    return MINE_SECRET_PARAM;
  int status = MINE_SECRET_OK;
  Bytes response;
  try {
    Request r = decode(request, length);
    const std::string appOwner = ownerScoped(r.flags) ? passwordOwner() : std::string{};
    std::thread worker([&] {
      GMainContext *context = g_main_context_new();
      g_main_context_push_thread_default(context);
      try {
        response = execute(r, appOwner);
      } catch (Failure e) {
        status = e.status;
      } catch (const std::bad_alloc &) {
        status = MINE_SECRET_ALLOCATE;
      } catch (...) {
        status = MINE_SECRET_FAILED;
      }
      g_main_context_pop_thread_default(context);
      g_main_context_unref(context);
    });
    worker.join();
    if (status || response.empty())
      return status;
    std::lock_guard guard(leaseMutex);
    if (!nextLease)
      return MINE_SECRET_FAILED;
    uint64_t id = nextLease++;
    *size = response.size();
    leases.emplace(id, std::move(response));
    *lease = id;
    return MINE_SECRET_OK;
  } catch (Failure e) {
    return e.status;
  } catch (const std::bad_alloc &) {
    return MINE_SECRET_ALLOCATE;
  } catch (...) {
    return MINE_SECRET_FAILED;
  }
}
extern "C" int32_t mine_host_secret_copy_result(uint64_t lease, uint8_t *output,
                                                uint64_t capacity) {
  std::lock_guard guard(leaseMutex);
  auto it = leases.find(lease);
  if (it == leases.end() || !output || capacity < it->second.size())
    return MINE_SECRET_PARAM;
  std::memcpy(output, it->second.data(), it->second.size());
  return MINE_SECRET_OK;
}
extern "C" void mine_host_secret_release_result(uint64_t lease) {
  std::lock_guard guard(leaseMutex);
  leases.erase(lease);
}
namespace mine {
uintptr_t secret_symbol(const std::string &name) {
  if (name == "_mine_host_secret_request")
    return reinterpret_cast<uintptr_t>(&mine_host_secret_request);
  if (name == "_mine_host_secret_copy_result")
    return reinterpret_cast<uintptr_t>(&mine_host_secret_copy_result);
  if (name == "_mine_host_secret_release_result")
    return reinterpret_cast<uintptr_t>(&mine_host_secret_release_result);
  return 0;
}
} // namespace mine
