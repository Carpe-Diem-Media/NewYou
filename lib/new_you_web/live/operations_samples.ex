defmodule NewYouWeb.OperationsSamples do
  @moduledoc "Fictional work queues and a small USDA SR Legacy reference sample for the preview."

  def page(:centre) do
    {"Work queue", ["Area", "Next step", "Waiting"],
     [
       item("intake", "Health intake", ["Confirm details", "12"], true, [
         "Intake received",
         "Waiting for participant confirmation"
       ]),
       item("plans", "Meal plans", ["Review exclusions", "3"], true, [
         "Access recorded",
         "Recheck catalogue fit before generation"
       ]),
       item("care", "Care requests", ["Assign reviewer", "4"], true, [
         "Requests received",
         "Check scope and availability"
       ])
     ]}
  end

  def page(:participants) do
    {"Participant directory", ["Name", "Programme", "Status"],
     [
       item("mia", "Mia Jacobs", ["Everyday wellness", "Active"], false, [
         "Intake confirmed",
         "Meal plan delivered"
       ]),
       item("sam", "Sam Botha", ["Nutrition", "Intake due"], true, [
         "Access recorded",
         "Waiting for intake"
       ]),
       item("lee", "Lee Adams", ["Everyday wellness", "Review"], true, [
         "Profile changed",
         "Safety review pending"
       ])
     ]}
  end

  def page(:health) do
    {"Health records", ["Participant", "Source", "Verification"],
     [
       item("mia", "Mia Jacobs", ["Self-report", "Confirmed"], false, [
         "Goal · regular meals",
         "Routine · weekday batch cooking"
       ]),
       item("lee", "Lee Adams", ["Updated intake", "Pending"], true, [
         "New exclusions reported",
         "Awaiting safety review"
       ])
     ]}
  end

  def page(:food) do
    {"Nutrients per 100 g of edible food", ["Food", "Energy", "Protein", "Carbs", "Fat"],
     [
       food("171477", "Chicken breast · roasted", 165, 31.02, 0, 3.57, "Meat only, without skin"),
       food("171705", "Avocado · raw", 160, 2, 8.53, 14.66, "All commercial varieties"),
       food(
         "172421",
         "Lentils · boiled",
         116,
         9.02,
         20.13,
         0.38,
         "Mature seeds, without added salt"
       )
     ]}
  end

  def page(:recipes) do
    {"Recipes and components", ["Recipe", "Meal", "Version", "Status"],
     [
       item(
         "bowl",
         "Chicken and avocado bowl",
         ["Lunch", "v3", "Draft"],
         true,
         [
           "2 portions · 20 minutes",
           "240 g roasted chicken breast",
           "120 g raw avocado",
           "Divide the cooked chicken and sliced avocado between two bowls."
         ],
         "Recipe preview"
       ),
       item(
         "lentils",
         "Lentil salad",
         ["Side", "v2", "In review"],
         true,
         [
           "2 portions · 10 minutes",
           "300 g boiled lentils",
           "100 g chopped tomato",
           "Toss together and serve."
         ],
         "Recipe preview"
       ),
       item(
         "oats",
         "Overnight oats",
         ["Breakfast", "v1", "Published"],
         false,
         ["1 portion · prepare ahead", "Combine oats, milk and apple. Chill overnight."],
         "Recipe preview"
       )
     ]}
  end

  def page(:nutrition) do
    {"Nutrition protocols", ["Method", "Structure", "Revision", "Status"],
     [
       item("three", "Everyday meals", ["3 meals", "v2", "In review"], true, [
         "Breakfast, lunch and dinner",
         "Review approved portions and substitutions before publication"
       ]),
       item("four", "Flexible meals", ["4 meals", "v1", "Draft"], false, [
         "Three meals and a snack",
         "Check all four slots against the protocol"
       ])
     ]}
  end

  def page(:plans) do
    {"Plan readiness and delivery", ["Participant", "Access", "Progress"],
     [
       item("sam", "Sam Botha", ["Recorded", "Awaiting intake"], true, [
         "Payment recorded",
         "Intake incomplete",
         "Generation has not started"
       ]),
       item("lee", "Lee Adams", ["Recorded", "Safety hold"], true, [
         "Profile updated",
         "Safety review pending",
         "Generation paused"
       ]),
       item("mia", "Mia Jacobs", ["Fulfilled", "Delivered"], false, [
         "Requirements confirmed",
         "Eligibility and catalogue checked",
         "Seven days validated",
         "Plan delivered"
       ])
     ]}
  end

  def page(:safety) do
    {"Eligibility reviews", ["Participant", "Reason", "Status"],
     [
       item("lee", "Lee Adams", ["Updated exclusions", "Paused"], true, [
         "Previous plan retained in history",
         "A new decision is required before another plan"
       ]),
       item("mia", "Mia Jacobs", ["Routine intake", "Complete"], false, [
         "Intake received",
         "Decision recorded"
       ])
     ]}
  end

  def page(:care) do
    {"Care requests", ["Participant", "Request", "Status"],
     [
       item("mia", "Mia Jacobs", ["Meal preparation", "Open"], true, [
         "Shared material · selected menu",
         "Next step · professional response"
       ]),
       item("sam", "Sam Botha", ["Shopping list", "Closed"], false, [
         "Question received",
         "Response delivered",
         "Case closed"
       ])
     ]}
  end

  defp food(id, name, energy, protein, carbs, fat, description) do
    item(
      id,
      name,
      ["#{energy} kcal", "#{protein} g", "#{carbs} g", "#{fat} g"],
      false,
      [
        description,
        "Per 100 g edible portion",
        "USDA FoodData Central · SR Legacy · FDC #{id}",
        "Reference sample only. Recipe use requires catalogue approval."
      ],
      "Source and basis"
    )
  end

  defp item(id, name, cells, attention, notes, heading \\ "Case notes") do
    %{id: id, name: name, cells: cells, attention: attention, notes: notes, heading: heading}
  end
end
