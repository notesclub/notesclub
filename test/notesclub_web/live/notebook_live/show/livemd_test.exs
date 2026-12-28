defmodule NotesclubWeb.NotebookLive.Show.LivemdTest do
  use Notesclub.DataCase

  alias NotesclubWeb.NotebookLive.Show.Livemd

  test "render/1 renders markdown, adds highlight class and highlights elixir code" do
    code = """
    # Test

    ```elixir
    1+1
    ```
    """

    assert Livemd.render(code) ==
             {:safe,
              "<h1>Test</h1>\n<pre class=\"highlight\"><code><span class=\"mi\">1</span><span class=\"o\">+</span><span class=\"mi\">1</span></code></pre>"}
  end

  test "render/1 removes javascript to prevent XSS" do
    {:safe, script_html} = Livemd.render("<script>alert('hi')</script>")
    refute script_html =~ "<script"
    refute script_html =~ "</script>"

    assert Livemd.render("<a href=\"javascript:alert('hi');\">hey</a>") ==
             {:safe, "<p><a>hey</a></p>"}
  end

  test "render/1 does not activate encoded HTML" do
    {:safe, html} = Livemd.render("&lt;img src=x onerror=alert(1)&gt;")

    refute html =~ "<img"
    assert html =~ "&lt;img"
  end

  test "render/1 keeps HTML in code blocks escaped" do
    {:safe, html} =
      Livemd.render("""
      ```text
      <img src=x onerror=alert(1)>
      ```
      """)

    refute html =~ "<img"
    assert html =~ "&lt;img"
  end

  test "highlighted Elixir code cannot introduce executable HTML" do
    {:safe, html} =
      Livemd.render("```elixir\n\"</code><img src=x onerror=alert(1)>\"\n```")

    document = Floki.parse_fragment!(html)
    assert Floki.find(document, "img, script, [onerror]") == []
    assert Floki.find(document, "span") != []
    assert Floki.text(document) =~ "<img src=x onerror=alert(1)>"
  end

  test "sanitizes the complete document after highlighting" do
    {:safe, html} =
      Livemd.render("""
      <pre class="highlight" onclick="alert(1)"><span class="mi" onmouseover="alert(1)">1</span></pre>
      """)

    document = Floki.parse_fragment!(html)
    assert Floki.find(document, "pre.highlight span.mi") != []
    assert Floki.find(document, "[onclick], [onmouseover]") == []
  end

  test "foreign HTML, event handlers, and encoded script URLs remain inert" do
    for content <- [
          ~s|<svg><style>&lt;/style&gt;&lt;img src=x onerror=alert(1)&gt;</style></svg>|,
          ~s|<math><mtext><img src=x onerror=alert(1)></mtext></math>|,
          ~s|<a href="jav&#x61;script:alert(1)" onclick="alert(1)">click</a>|,
          ~s|<img src="https://example.com/image.png" onload="alert(1)">|
        ] do
      {:safe, html} = Livemd.render(content)
      document = Floki.parse_fragment!(html)

      assert Floki.find(document, "script, svg, math, style, [onerror], [onload], [onclick]") ==
               []

      refute Enum.any?(
               Floki.attribute(document, "a", "href"),
               &String.starts_with?(&1, "javascript:")
             )
    end
  end

  test "only loads remote notebook images from trusted GitHub hosts" do
    {:safe, html} =
      Livemd.render("""
      ![tracked](https://attacker.example/pixel.png)
      ![github](https://raw.githubusercontent.com/owner/repo/main/image.png)
      """)

    document = Floki.parse_fragment!(html)

    refute Enum.any?(
             Floki.attribute(document, "img", "src"),
             &String.contains?(&1, "attacker.example")
           )

    assert Floki.attribute(document, "img", "src") == [
             "https://raw.githubusercontent.com/owner/repo/main/image.png"
           ]
  end

  test "render/1 rewrites each local notebook link without changing external links or code" do
    markdown =
      "[One](../one.livemd) [Two](../two.livemd#part) [Remote](https://example.org/book.livemd) `../file.livemd`"

    {:safe, html} = Livemd.render(markdown)
    document = Floki.parse_fragment!(html)

    assert Floki.attribute(document, "a", "href") == [
             "../one",
             "../two#part",
             "https://example.org/book.livemd"
           ]

    assert Floki.text(Floki.find(document, "code")) == "../file.livemd"
  end

  # DockYard-Academy has many notebooks with navigation links at the bottom
  # Example: https://notes.club/DockYard-Academy/curriculum/exercises/timer
  test "render/1 removes local .livemd links" do
    assert Livemd.render("[Score Tracker](../exercises/score_tracker.livemd)") ==
             {:safe, "<p><a href=\"../exercises/score_tracker\">Score Tracker</a></p>"}
  end

  test "render/1 does NOT change mermaid code blocks" do
    code = """
    ```mermaid
    whatever
    ```
    """

    assert Livemd.render(code) ==
             {:safe, "<pre><code class=\"makeup mermaid\">whatever\n</code></pre>"}
  end
end
