defmodule NewYou.Learning.Examples do
  @moduledoc "Synthetic, non-medical example data for the learning workspace."

  alias NewYou.Learning.{Course, Progress}

  @doc "Builds the synthetic learning workspace for the supplied date."
  @spec seed(Date.t()) :: map()
  def seed(today) do
    mia = person("Mia Jacobs", "mia.jacobs@example.test")
    other = person("Alex Example", "alex@example.test")
    members = [mia["id"], other["id"]]

    flagship = flagship_course()
    self_paced = self_paced_course()

    scheduled_edition = edition(flagship, "Nuwe Jy demo edition", Date.add(today, -2), members)
    self_paced_edition = edition(self_paced, "Journaling demo edition", today, members)

    [first_lesson, second_lesson | _] = Course.lessons(flagship)

    attempt =
      Progress.attempt(scheduled_edition, mia["id"], today)
      |> Map.put("current", second_lesson["id"])
      |> Map.put("done", [first_lesson["id"]])
      |> Map.put("bookmarks", [first_lesson["id"]])

    %{
      "courses" => [flagship, self_paced],
      "editions" => [scheduled_edition, self_paced_edition],
      "attempts" => [attempt],
      "people" => [mia, other],
      "notes" => %{}
    }
  end

  defp flagship_course do
    lessons = [
      lesson(
        1,
        "Notice one detail",
        "video",
        [
          block(
            "video",
            "A flower in the breeze",
            "Transcript: In this clip, we see a flower moving gently in the breeze. Take a moment to notice one color or shape. This is an observation, not a diagnosis.",
            "/images/guide/flower.mp4"
          )
        ]
      ),
      lesson(
        2,
        "Choose one small action",
        "exercise",
        [
          block(
            "action",
            "Try a small action",
            "Choose one ordinary task you can finish today. If this prompt does not fit, choose another small task.",
            ""
          ),
          block(
            "reflection",
            "Reflect on your choice",
            "What helped you choose this action? Keep your answer private and write only what you want to remember.",
            ""
          )
        ]
      ),
      lesson(
        3,
        "Learn from a simple example",
        "reading",
        [
          block(
            "image",
            "A path through a meadow",
            "A quiet outdoor scene for this lesson's observation exercise.",
            "/images/guide/meadow.jpg"
          ),
          block(
            "table",
            "Observation and next step",
            "Notice | Possible next step\nA color or shape | Name one detail\nA sound nearby | Pause and listen\nA task to do | Choose one small action",
            ""
          ),
          quiz_block()
        ]
      )
    ]

    course(
      "Nuwe Jy 50-dae uitdaging",
      "A fictional, non-medical learning demo about attention, small choices, and reflection.",
      "/images/guide/hills.jpg",
      "scheduled",
      50,
      lessons
    )
  end

  defp self_paced_course do
    lessons = [
      lesson(
        1,
        "Start a simple journal",
        "reading",
        [
          block(
            "text",
            "A short note is enough",
            "Choose one thing from today that you want to remember. A word or a sentence is enough.",
            ""
          ),
          block(
            "reflection",
            "Write a private note",
            "What would you like to carry into tomorrow?",
            ""
          )
        ]
      ),
      lesson(
        2,
        "Review what you noticed",
        "reading",
        [
          block(
            "text",
            "Look back at your note",
            "Notice a word or detail that still feels useful. You can keep, change, or skip your note.",
            ""
          )
        ]
      )
    ]

    course(
      "A short journaling practice",
      "A fictional, non-medical self-paced learning demo.",
      "/images/guide/journal.jpg",
      "free",
      7,
      lessons
    )
  end

  defp course(title, summary, cover, mode, duration, lessons) do
    module = %{Course.module() | "title" => title, "lessons" => lessons}

    %{
      Course.new()
      | "title" => title,
        "summary" => summary,
        "cover" => cover,
        "mode" => mode,
        "duration" => duration,
        "certificate" => mode == "scheduled",
        "modules" => [module]
    }
  end

  defp lesson(day, title, layout, blocks) do
    topic = %{Course.topic() | "title" => title, "blocks" => blocks}

    %{
      Course.lesson()
      | "day" => day,
        "title" => title,
        "layout" => layout,
        "topics" => [topic]
    }
  end

  defp block(type, title, body, url) do
    %{Course.block(type) | "title" => title, "body" => body, "url" => url}
  end

  defp quiz_block do
    %{
      Course.block("quiz")
      | "title" => "Which prompt gives a clear first step?",
        "body" => "Choose the option that names a manageable action.",
        "options" => [
          "Solve everything at once",
          "Name one specific action you can try",
          "Wait for someone else to choose for you"
        ],
        "answer" => 1,
        "feedback" =>
          "A specific, manageable action gives you a clear first step. Adjust it to fit your own circumstances."
    }
  end

  defp edition(course, name, start, members) do
    %{
      "id" => Course.id(),
      "course" => course,
      "name" => name,
      "start" => Date.to_iso8601(start),
      "version" => 1,
      "access_days" => 0,
      "members" => members
    }
  end

  defp person(name, email) do
    %{"id" => Course.id(), "name" => name, "email" => email}
  end
end
