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
         {:intro, "Introduction", ".wellness__intro",
          "Choose a comfortable pace and enjoy some time outside."},
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "wellness-walk"}
       ]},
      {:workout, "Workout detail", "Movement", "wellness-walk",
       [
         {:title, "Heading", "h2", "A walk around the block"},
         {:intro, "Introduction", ".wellness__intro", "A gentle 15-minute session for your day."}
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
         {:image_1, "Photo 1", "[data-photo=\"1\"]", "forest"}
       ]},
      {:lesson, "Lesson and resources", "Learning", "hikers",
       [
         {:title, "Heading", "h2", "Find your comfortable pace"},
         {:intro, "Introduction", ".wellness__intro", "Walk Your Way · Week 2"}
       ]}
    ]
  end
end
