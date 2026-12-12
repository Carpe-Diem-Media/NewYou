defmodule NewYouWeb.FrameSets.Wellness do
  @moduledoc false
  def frames do
    [
      {:recipes, "Recipe cards", "Food", "wellness-bowl",
       [
         {:title, "Heading", "h2", "Recipes for your week"},
         {:intro, "Introduction", ".wellness__intro", "Simple ideas for meals at home."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "wellness-bowl"},
         {:image_2, "Photo 2", "[data-photo=\"2\"]", "wellness-breakfast"}
       ]},
      {:recipe_detail, "Recipe detail", "Food", "wellness-bowl",
       [
         {:title, "Heading", "h2", "Rainbow grain bowl"},
         {:intro, "Introduction", ".wellness__intro", "A fresh, flexible lunch for two."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "wellness-bowl"}
       ]},
      {:meal_plan, "Weekly meal plan", "Food", "wellness-breakfast",
       [
         {:title, "Heading", "h2", "A little planning goes a long way"},
         {:intro, "Introduction", ".wellness__intro", "A sample week of simple meals."}
       ]},
      {:shopping_list, "Shopping checklist", "Food", "wellness-bowl",
       [
         {:title, "Heading", "h2", "Shopping list"},
         {:intro, "Introduction", ".wellness__intro",
          "Tick off what you already have or add to your basket."}
       ]},
      {:exercise_card, "Exercise card", "Movement", "wellness-walk",
       [
         {:title, "Heading", "h2", "Make room for movement"},
         {:intro, "Introduction", ".wellness__intro", "Find a way to move that fits your day."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "wellness-walk"}
       ]},
      {:workout, "Workout detail", "Movement", "wellness-walk",
       [
         {:title, "Heading", "h2", "A gentle stretch"},
         {:intro, "Introduction", ".wellness__intro", "A short movement session for your day."}
       ]},
      {:daily_checkin, "Daily check-in", "Wellness", "ridge",
       [
         {:title, "Heading", "h2", "How are you feeling today?"},
         {:intro, "Introduction", ".wellness__intro", "Take a moment to check in with yourself."}
       ]},
      {:guided_player, "Guided player", "Wellness", "forest",
       [
         {:title, "Heading", "h2", "A moment to pause"},
         {:intro, "Introduction", ".wellness__intro",
          "Press play and take a few minutes for yourself."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "lotus"}
       ]},
      {:lesson, "Lesson and resources", "Learning", "forest",
       [
         {:title, "Heading", "h2", "What gives you energy?"},
         {:intro, "Introduction", ".wellness__intro", "Your wellness rhythm · Week 2"}
       ]}
    ]
  end
end
