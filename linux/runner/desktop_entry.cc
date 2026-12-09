#include "desktop_entry.h"

#include <gio/gio.h>
#include <glib.h>
#include <glib/gstdio.h>

#include <cstring>
#include <string>

namespace {

constexpr const char* kOwnerMarker = "X-Komet-Generated=true";

constexpr const char* kSchemeMimeTypes[] = {
    "x-scheme-handler/komet",
    "x-scheme-handler/max",
};

std::string executable_path() {
  g_autofree gchar* link = g_file_read_link("/proc/self/exe", nullptr);
  if (link == nullptr) {
    return {};
  }
  g_autofree gchar* path = g_canonicalize_filename(link, nullptr);
  return path;
}

std::string applications_dir() {
  g_autofree gchar* dir =
      g_build_filename(g_get_user_data_dir(), "applications", nullptr);
  g_mkdir_with_parents(dir, 0755);
  return dir;
}

std::string desktop_file_path() {
  g_autofree gchar* path = g_build_filename(
      applications_dir().c_str(), APPLICATION_ID ".desktop", nullptr);
  return path;
}

std::string escape_string_value(const std::string& value) {
  std::string escaped;
  for (char c : value) {
    if (c == '\\') {
      escaped += "\\\\";
    } else if (c == '\n') {
      escaped += "\\n";
    } else {
      escaped += c;
    }
  }
  return escaped;
}

std::string quote_exec_argument(const std::string& argument) {
  std::string quoted = "\"";
  for (char c : argument) {
    if (c == '"' || c == '`' || c == '$' || c == '\\') {
      quoted += '\\';
    }
    if (c == '%') {
      quoted += '%';
    }
    quoted += c;
  }
  quoted += '"';
  return escape_string_value(quoted);
}

std::string desktop_entry_contents(const std::string& executable,
                                   const std::string& icon) {
  std::string mime_types;
  for (const char* mime_type : kSchemeMimeTypes) {
    if (!mime_types.empty()) {
      mime_types += ';';
    }
    mime_types += mime_type;
  }
  return "[Desktop Entry]\n"
         "Type=Application\n"
         "Name=Komet\n"
         "Exec=" +
         quote_exec_argument(executable) +
         " %u\n"
         "Icon=" +
         escape_string_value(icon) +
         "\n"
         "Terminal=false\n"
         "NoDisplay=true\n"
         "MimeType=" +
         mime_types + ";\n" + kOwnerMarker + "\n";
}

void run(const std::string& command) {
  g_spawn_command_line_sync(command.c_str(), nullptr, nullptr, nullptr,
                            nullptr);
}

void register_mime_types(const std::string& applications_directory) {
  g_autofree gchar* quoted_file =
      g_shell_quote(APPLICATION_ID ".desktop");
  for (const char* mime_type : kSchemeMimeTypes) {
    run(std::string("xdg-mime default ") + quoted_file + " " + mime_type);
  }
  g_autofree gchar* quoted_dir = g_shell_quote(applications_directory.c_str());
  run(std::string("update-desktop-database ") + quoted_dir);
}

bool written_by_komet(const std::string& path) {
  g_autofree gchar* contents = nullptr;
  if (!g_file_get_contents(path.c_str(), &contents, nullptr, nullptr)) {
    return !g_file_test(path.c_str(), G_FILE_TEST_EXISTS);
  }
  return strstr(contents, kOwnerMarker) != nullptr;
}

bool declares_scheme_handlers(const gchar* path) {
  g_autoptr(GKeyFile) entry = g_key_file_new();
  if (!g_key_file_load_from_file(entry, path, G_KEY_FILE_NONE, nullptr)) {
    return false;
  }
  g_auto(GStrv) declared = g_key_file_get_string_list(
      entry, G_KEY_FILE_DESKTOP_GROUP, G_KEY_FILE_DESKTOP_KEY_MIME_TYPE,
      nullptr, nullptr);
  if (declared == nullptr) {
    return false;
  }
  for (const char* mime_type : kSchemeMimeTypes) {
    if (!g_strv_contains(declared, mime_type)) {
      return false;
    }
  }
  return true;
}

bool system_desktop_entry_handles_schemes() {
  const gchar* const* data_dirs = g_get_system_data_dirs();
  for (const gchar* const* dir = data_dirs; *dir != nullptr; dir++) {
    g_autofree gchar* path = g_build_filename(
        *dir, "applications", APPLICATION_ID ".desktop", nullptr);
    if (g_file_test(path, G_FILE_TEST_IS_REGULAR) &&
        declares_scheme_handlers(path)) {
      return true;
    }
  }
  return false;
}

bool is_default_scheme_handler() {
  for (const char* mime_type : kSchemeMimeTypes) {
    g_autoptr(GAppInfo) handler =
        g_app_info_get_default_for_type(mime_type, FALSE);
    if (handler == nullptr ||
        g_strcmp0(g_app_info_get_id(handler), APPLICATION_ID ".desktop") !=
            0) {
      return false;
    }
  }
  return true;
}

}  // namespace

std::string desktop_entry_icon_path() {
  const std::string dir = executable_path();
  if (dir.empty()) {
    return {};
  }
  g_autofree gchar* executable_dir =
      g_path_get_dirname(dir.c_str());
  g_autofree gchar* icon =
      g_build_filename(executable_dir, "data", "flutter_assets", "assets",
                       "komet_icon.png", nullptr);
  return icon;
}

void desktop_entry_ensure() {
  const std::string applications_directory = applications_dir();
  const std::string path = desktop_file_path();
  if (!written_by_komet(path)) {
    return;
  }

  g_autofree gchar* legacy = g_build_filename(
      applications_directory.c_str(), "komet-url-handler.desktop", nullptr);
  g_remove(legacy);

  if (system_desktop_entry_handles_schemes()) {
    g_remove(path.c_str());
    if (!is_default_scheme_handler()) {
      register_mime_types(applications_directory);
    }
    return;
  }

  const std::string executable = executable_path();
  const std::string icon = desktop_entry_icon_path();
  if (executable.empty() || icon.empty()) {
    return;
  }

  const std::string contents = desktop_entry_contents(executable, icon);

  g_autofree gchar* existing = nullptr;
  gsize existing_size = 0;
  if (g_file_get_contents(path.c_str(), &existing, &existing_size, nullptr) &&
      std::string(existing, existing_size) == contents) {
    if (!is_default_scheme_handler()) {
      register_mime_types(applications_directory);
    }
    return;
  }

  if (!g_file_set_contents(path.c_str(), contents.c_str(), contents.size(),
                           nullptr)) {
    return;
  }

  register_mime_types(applications_directory);
}
