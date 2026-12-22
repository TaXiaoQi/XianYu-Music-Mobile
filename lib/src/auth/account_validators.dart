import '../rust/api.dart' as rust;

/// 账号输入校验统一出口：页面不直接调用 Rust FFI。
bool isValidEmail({required String email}) => rust.isValidEmail(email: email);

String? validateCiyuanxiId({required String id}) =>
    rust.validateCiyuanxiId(id: id);
