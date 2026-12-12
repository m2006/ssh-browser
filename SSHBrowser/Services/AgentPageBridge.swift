import Foundation

/// 从智能体发往某个标签页的一次 JS 命令。
struct AgentPageCommand: Identifiable, Equatable {
    let id: UUID
    var tabID: UUID
    var script: String
}

enum AgentPageScripts {
    /// 给可交互元素打上临时 id，返回一份紧凑的页面结构。
    static let snapshot = #"""
    (function () {
      var selector = 'a,button,input,textarea,select,[role="button"],[role="link"],[contenteditable="true"]';
      var nodes = Array.prototype.slice.call(document.querySelectorAll(selector));
      nodes = nodes.filter(function (el) {
        var rect = el.getBoundingClientRect();
        if (rect.width < 2 || rect.height < 2) return false;
        var style = window.getComputedStyle(el);
        if (style.visibility === 'hidden' || style.display === 'none') return false;
        return true;
      }).slice(0, 150);
      window.__lanSeq = window.__lanSeq || 0;
      var lines = [];
      nodes.forEach(function (el) {
        var id = 'lan-' + (++window.__lanSeq);
        el.setAttribute('data-lan-id', id);
        var tag = el.tagName.toLowerCase();
        var type = el.getAttribute('type');
        var label = (el.innerText || el.value || el.getAttribute('aria-label') || el.getAttribute('placeholder') || el.getAttribute('title') || '').trim().replace(/\s+/g, ' ').slice(0, 90);
        if (tag === 'input' && type === 'password') label = '（密码框，需手动填写）';
        lines.push('[' + id + '] ' + tag + (type ? '[' + type + ']' : '') + ' ' + label);
      });
      return lines.length ? lines.join('\n') : '没有找到可交互元素。';
    })();
    """#

    static func click(id: String) -> String {
        #"""
        (function () {
          var el = document.querySelector('[data-lan-id="\#(escape(id))"]');
          if (!el) return '找不到元素，页面可能已经变化，请重新获取页面。';
          if (el.type === 'password') return '密码框需要你手动填写。';
          el.scrollIntoView({ block: 'center' });
          el.click();
          var label = (el.innerText || el.value || el.getAttribute('aria-label') || '元素').trim().slice(0, 60);
          return '已点击 ' + label;
        })();
        """#
    }

    static func fill(id: String, text: String) -> String {
        #"""
        (function () {
          var el = document.querySelector('[data-lan-id="\#(escape(id))"]');
          if (!el) return '找不到元素，页面可能已经变化，请重新获取页面。';
          if (el.type === 'password') return '密码框需要你手动填写。';
          var value = \#(jsonString(text));
          if (el.isContentEditable) {
            el.textContent = value;
            el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: value }));
          } else if (el.tagName === 'SELECT') {
            el.value = value;
          } else {
            var proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
            var setter = Object.getOwnPropertyDescriptor(proto, 'value');
            if (setter && setter.set) { setter.set.call(el, value); } else { el.value = value; }
            el.dispatchEvent(new Event('input', { bubbles: true }));
          }
          el.dispatchEvent(new Event('change', { bubbles: true }));
          el.focus();
          var label = (el.getAttribute('aria-label') || el.getAttribute('placeholder') || el.name || '输入框');
          return '已填写 ' + label;
        })();
        """#
    }

    static func scroll(direction: String) -> String {
        let amount = direction == "up" ? "-0.85" : "0.85"
        return #"""
        (function () {
          window.scrollBy({ top: window.innerHeight * \#(amount), behavior: 'smooth' });
          return '已向\#(direction == "up" ? "上" : "下")滚动';
        })();
        """#
    }

    // MARK: - 转义

    /// 放进 JS 双引号字符串里的安全内容。
    private static func escape(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "")
    }

    /// 用 JSON 编码生成 JS 字符串字面量，避免引号和换行问题。
    private static func jsonString(_ raw: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [raw]),
              let json = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        // ["abc"] → "abc"
        return String(json.dropFirst().dropLast())
    }

    static func format(result: Any?) -> String {
        switch result {
        case let string as String:
            return string
        case let number as NSNumber:
            return number.stringValue
        case .none:
            return "页面没有返回内容。"
        default:
            return String(describing: result)
        }
    }
}
