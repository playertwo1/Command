using System.Collections.Generic;
using Command.Models;

namespace Command.Services
{
    public interface IWindowManagementService
    {
        IReadOnlyList<DesktopWindowDto> ListWindows();
        WindowActionResultDto ExecuteAction(long handle, WindowActionRequest request);
    }
}
